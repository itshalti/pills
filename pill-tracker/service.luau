--!nonstrict
-- Pill Tracker service: owns the pill list and "taken today" flag, persists them,
-- publishes pill.state and sends repeating reminders. Bar and panel only read
-- pill.state and send commands through noctalia.state.set("pill.cmd", ...).

noctalia.setUpdateInterval(30000)

local DEFAULT_REMIND = { enabled = true, hour = 9, minute = 0, every = 30 }
local data = { pills = {}, takenDate = "", nextId = 1, remind = table.clone(DEFAULT_REMIND) }
local lastRemindAt = 0

-- ── dates ────────────────────────────────────────────────────────────────

local function today(): string
  return os.date("%Y-%m-%d")
end

-- Local noon of a YYYY-MM-DD date (os.time normalizes day overflow, e.g. Jan 32 -> Feb 1).
local function noonTime(s: string, addDays: number?): number?
  local y, m, d = string.match(s or "", "^(%d+)-(%d+)-(%d+)$")
  if y == nil then
    return nil
  end
  return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d) + (addDays or 0), hour = 12 })
end

local function shiftDate(s: string, days: number): string
  return os.date("%Y-%m-%d", noonTime(s, days) or noonTime(today(), days))
end

-- Dose due on `date`: alternating pills take dose on anchor-parity days, doseB on the others.
local function doseFor(pill, date: string): string
  if not pill.alt then
    return pill.dose or ""
  end
  local a, t = noonTime(pill.anchor), noonTime(date)
  if a == nil or t == nil then
    return pill.dose or ""
  end
  -- DST makes a "day" 23-25h; rounding keeps the day count exact in every time zone.
  local days = math.floor((t - a) / 86400 + 0.5)
  return if days % 2 == 0 then (pill.dose or "") else (pill.doseB or "")
end

-- Self-check: alternation runs straight across month ends and is not shifted by skipped days.
do
  local p = { alt = true, dose = "40", doseB = "60", anchor = "2026-01-30" }
  assert(doseFor(p, "2026-01-30") == "40")
  assert(doseFor(p, "2026-01-31") == "60")
  assert(doseFor(p, "2026-02-01") == "40")
  assert(doseFor(p, "2026-02-02") == "60")
  assert(doseFor(p, "2026-01-29") == "60")
  assert(doseFor({ alt = false, dose = "5" }, "2026-02-02") == "5")
  assert(shiftDate("2026-12-31", 1) == "2027-01-01")
end

-- ── persistence ──────────────────────────────────────────────────────────

local function dataPath()
  local dir = noctalia.pluginDataDir()
  return if dir ~= nil then dir .. "/data.json" else nil
end

-- Write to a temp file and rename over data.json, so a crash mid-write never leaves half a file.
local function save()
  local path = dataPath()
  local encoded = noctalia.json.encode(data)
  if path == nil or encoded == nil then
    return
  end
  local ok, err = noctalia.writeFile(path .. ".tmp", encoded)
  if ok then
    ok, err = noctalia.renameFile(path .. ".tmp", path)
  end
  if not ok then
    noctalia.notifyError(noctalia.tr("title"), noctalia.tr("notifications.save_failed", { err = tostring(err) }))
  end
end

local function load()
  local path = dataPath()
  local raw = path and noctalia.readFile(path)
  local decoded = raw and noctalia.json.decode(raw)
  if type(decoded) ~= "table" then
    if raw ~= nil and raw ~= "" then
      -- keep the unreadable file, or the next save would overwrite the only copy
      noctalia.writeFile(path .. ".broken", raw)
      noctalia.log("pill-tracker: data.json unreadable, copied to data.json.broken")
    end
    return
  end
  -- keep only well-formed rows: one bad entry must not crash publish() for all
  local maxId = 0
  for _, p in ipairs(type(decoded.pills) == "table" and decoded.pills or {}) do
    if type(p) == "table" and type(p.id) == "number" then
      table.insert(data.pills, p)
      maxId = math.max(maxId, p.id)
    end
  end
  data.takenDate = type(decoded.takenDate) == "string" and decoded.takenDate or ""
  -- never reuse an id: remove/swap act on the first pill with a matching id
  data.nextId = math.max(tonumber(decoded.nextId) or 0, maxId + 1)
  if type(decoded.remind) == "table" then
    data.remind = decoded.remind
  end
end

-- Reminder settings live in data.json (edited from the panel), validated here.
local function validRemind(r)
  local h, m, e = tonumber(r.hour), tonumber(r.minute), tonumber(r.every)
  if h == nil or m == nil or e == nil then
    return nil
  end
  h, m, e = math.floor(h), math.floor(m), math.floor(e)
  if h < 0 or h > 23 or m < 0 or m > 59 or e < 5 or e > 240 then
    return nil
  end
  return { enabled = r.enabled ~= false, hour = h, minute = m, every = e }
end

-- ── state ────────────────────────────────────────────────────────────────

local publishedDate = ""

local function publish()
  local date = today()
  publishedDate = date
  local rows = {}
  for _, p in ipairs(data.pills) do
    table.insert(rows, {
      id = p.id,
      name = p.name or "",
      unit = p.unit or "",
      dose = p.dose or "",
      doseB = p.doseB or "",
      alt = p.alt == true,
      todayDose = doseFor(p, date),
    })
  end
  noctalia.state.set("pill.state", { pills = rows, taken = data.takenDate == date, remind = data.remind })
end

local function findPill(id)
  for i, p in ipairs(data.pills) do
    if p.id == id then
      return p, i
    end
  end
  return nil, nil
end

local function str(v)
  return if type(v) == "string" then v else ""
end

local function handle(cmd)
  local op = cmd.op
  if op == "add" then
    if str(cmd.name) == "" or str(cmd.dose) == "" then
      return
    end
    table.insert(data.pills, {
      id = data.nextId,
      name = str(cmd.name),
      unit = str(cmd.unit),
      dose = str(cmd.dose),
      doseB = str(cmd.doseB),
      alt = cmd.alt == true and str(cmd.doseB) ~= "",
      anchor = today(), -- today takes the first dose
    })
    data.nextId += 1
  elseif op == "remove" then
    local _, i = findPill(cmd.id)
    if i == nil then
      return
    end
    table.remove(data.pills, i)
  elseif op == "swap" then
    local p = findPill(cmd.id)
    if p == nil then
      return
    end
    p.anchor = shiftDate(p.anchor or today(), 1)
  elseif op == "take" then
    data.takenDate = today()
  elseif op == "settings" then
    local r = validRemind(cmd)
    if r == nil then
      return
    end
    data.remind = r
    lastRemindAt = 0 -- apply the new schedule right away
  elseif op == "untake" then
    data.takenDate = ""
    lastRemindAt = 0
  else
    return
  end
  save()
  publish()
end

noctalia.state.watch("pill.cmd", function(cmd)
  if type(cmd) == "table" then
    handle(cmd)
    noctalia.state.set("pill.cmd", nil)
  end
end)

-- CLI / keybind: noctalia msg plugin halti/pill-tracker:service all take|untake
-- or: ... all cmd '{"op":"add","name":"X","dose":"1","unit":"mg"}'
function onIpc(event, payload)
  if event == "take" or event == "untake" then
    handle({ op = event })
  elseif event == "cmd" then
    local cmd = noctalia.json.decode(payload or "")
    if type(cmd) == "table" then
      handle(cmd)
    end
  end
end

-- ── reminders ────────────────────────────────────────────────────────────

local function maybeRemind()
  local r = data.remind
  if not r.enabled or data.takenDate == today() or #data.pills == 0 then
    return
  end
  local now = os.date("*t")
  local startMin = r.hour * 60 + r.minute
  if now.hour * 60 + now.min < startMin then
    return
  end
  local since = os.time() - lastRemindAt
  -- since < 0: the clock was set back; don't stay silent until it catches up
  if since >= 0 and since < r.every * 60 then
    return
  end
  lastRemindAt = os.time()
  local parts = {}
  for _, p in ipairs(data.pills) do
    table.insert(parts, `{p.name} {doseFor(p, today())} {p.unit}`)
  end
  noctalia.notify(noctalia.tr("title"), noctalia.tr("notifications.remind", { list = table.concat(parts, ", ") }))
end

function update()
  if today() ~= publishedDate then
    lastRemindAt = 0
    publish() -- midnight: dot turns red, alternating doses flip
  end
  maybeRemind()
end

load()
data.remind = validRemind(data.remind) or table.clone(DEFAULT_REMIND)
assert(validRemind({ hour = 24, minute = 0, every = 30 }) == nil and validRemind({ hour = 9, minute = 0, every = 4 }) == nil)
publish()
