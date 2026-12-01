--!nonstrict
-- Pill Tracker service: the only owner of data. Each pill has its own intake times and a
-- schedule (daily / every N days / weekdays); every pill x time is a separate "slot" that is
-- marked taken for today. Publishes pill.state, sends repeating reminders for overdue slots,
-- and handles commands from the bar/panel (state key pill.cmd) and from IPC.

noctalia.setUpdateInterval(30000)

local DEFAULT_REMIND = { enabled = true, every = 30 }
local data = { pills = {}, nextId = 1, remind = table.clone(DEFAULT_REMIND), day = "", taken = {} }
local lastRemindAt = 0
local lastOverdue = 0
local publishedSig = ""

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

-- Whole days from a to b. DST makes a "day" 23-25h; rounding keeps the count exact in every zone.
local function daysBetween(a: string, b: string): number?
  local ta, tb = noonTime(a), noonTime(b)
  if ta == nil or tb == nil then
    return nil
  end
  return math.floor((tb - ta) / 86400 + 0.5)
end

-- 1 = Monday .. 7 = Sunday
local function isoWeekday(date: string): number
  local wday = os.date("*t", noonTime(date) or os.time()).wday -- 1 = Sunday
  return (wday + 5) % 7 + 1
end

local function nowHHMM(): string
  return os.date("%H:%M")
end

-- "9:5" / "09:05" -> "09:05"; nil when invalid
local function normTime(s): string?
  local h, m = string.match(type(s) == "string" and noctalia.string.trim(s) or "", "^(%d%d?):(%d%d)$")
  h, m = tonumber(h), tonumber(m)
  if h == nil or m == nil or h > 23 or m > 59 then
    return nil
  end
  return string.format("%02d:%02d", h, m)
end

-- ── schedule ─────────────────────────────────────────────────────────────

local function isScheduled(p, date: string): boolean
  if p.sched == "every" then
    local d = daysBetween(p.anchor, date)
    return d ~= nil and d % (p.every or 1) == 0
  elseif p.sched == "weekdays" then
    local wd = isoWeekday(date)
    for _, x in ipairs(p.days or {}) do
      if x == wd then
        return true
      end
    end
    return false
  end
  return true
end

-- Dose due on `date`: alternating (daily only) pills take dose on anchor-parity days, doseB on the others.
local function doseFor(p, date: string): string
  if not p.alt then
    return p.dose or ""
  end
  local d = daysBetween(p.anchor, date)
  if d == nil then
    return p.dose or ""
  end
  return if d % 2 == 0 then (p.dose or "") else (p.doseB or "")
end

local function slotKey(id, time): string
  return `{id}@{time}`
end

-- Self-checks: alternation and N-day schedules run straight across month/year ends and DST.
do
  local p = { alt = true, dose = "40", doseB = "60", anchor = "2026-01-30" }
  assert(doseFor(p, "2026-01-30") == "40")
  assert(doseFor(p, "2026-01-31") == "60")
  assert(doseFor(p, "2026-02-01") == "40")
  assert(doseFor(p, "2026-01-29") == "60")
  assert(doseFor({ alt = false, dose = "5" }, "2026-02-02") == "5")
  assert(shiftDate("2026-12-31", 1) == "2027-01-01")
  local e = { sched = "every", every = 3, anchor = "2026-12-30" }
  assert(isScheduled(e, "2026-12-30") and isScheduled(e, "2027-01-02") and not isScheduled(e, "2026-12-31"))
  assert(isoWeekday("2026-11-30") == 1 and isoWeekday("2026-12-06") == 7) -- Mon, Sun
  local w = { sched = "weekdays", days = { 1, 3 } }
  assert(isScheduled(w, "2026-11-30") and not isScheduled(w, "2026-12-01"))
  assert(normTime("9:05") == "09:05" and normTime("24:00") == nil and normTime("x") == nil)
end

-- ── validation ───────────────────────────────────────────────────────────

local function str(v)
  return if type(v) == "string" then noctalia.string.trim(v) else ""
end

-- Times list -> sorted unique valid "HH:MM" list (nil if empty).
local function validTimes(list)
  if type(list) ~= "table" then
    return nil
  end
  local seen, out = {}, {}
  for _, t in ipairs(list) do
    local n = normTime(t)
    if n and not seen[n] then
      seen[n] = true
      table.insert(out, n)
    end
  end
  table.sort(out)
  return if #out > 0 then out else nil
end

-- Pill fields from a command or a stored row; nil when unusable.
local function validPill(c)
  local name, dose = str(c.name), str(c.dose)
  local times = validTimes(c.times)
  if name == "" or dose == "" or times == nil then
    return nil
  end
  local sched = if c.sched == "every" or c.sched == "weekdays" then c.sched else "daily"
  local p = { name = name, dose = dose, unit = str(c.unit), times = times, sched = sched, alt = false, doseB = "" }
  if sched == "daily" and c.alt == true and str(c.doseB) ~= "" then
    p.alt, p.doseB = true, str(c.doseB)
  elseif sched == "every" then
    local n = math.floor(tonumber(c.every) or 0)
    if n < 2 or n > 365 then
      return nil
    end
    p.every = n
  elseif sched == "weekdays" then
    local days, seen = {}, {}
    for _, d in ipairs(type(c.days) == "table" and c.days or {}) do
      d = math.floor(tonumber(d) or 0)
      if d >= 1 and d <= 7 and not seen[d] then
        seen[d] = true
        table.insert(days, d)
      end
    end
    if #days == 0 then
      return nil
    end
    table.sort(days)
    p.days = days
  end
  return p
end

local function validRemind(r)
  local e = math.floor(tonumber(type(r) == "table" and r.every or nil) or 0)
  if e < 5 or e > 240 then
    return nil
  end
  return { enabled = r.enabled ~= false, every = e }
end

-- ── persistence ──────────────────────────────────────────────────────────

local function dataPath()
  local dir = noctalia.pluginDataDir()
  return if dir ~= nil then dir .. "/data.json" else nil
end

-- Write to a temp file and rename over data.json, so a crash mid-write never leaves half a file.
local function save(): boolean
  local path = dataPath()
  local encoded = noctalia.json.encode(data)
  if path == nil or encoded == nil then
    return false
  end
  local ok, err = noctalia.writeFile(path .. ".tmp", encoded)
  if ok then
    ok, err = noctalia.renameFile(path .. ".tmp", path)
  end
  if not ok then
    noctalia.notifyError(noctalia.tr("title"), noctalia.tr("notifications.save_failed", { err = tostring(err) }))
  end
  return ok == true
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
  -- v1 data had one global reminder time and no per-pill times: use it as each pill's time.
  local legacyTime = "09:00"
  if type(decoded.remind) == "table" and tonumber(decoded.remind.hour) then
    legacyTime = normTime(`{decoded.remind.hour}:{string.format("%02d", tonumber(decoded.remind.minute) or 0)}`) or legacyTime
  end
  -- keep only well-formed rows: one bad entry must not crash publish() for all
  local maxId = 0
  for _, row in ipairs(type(decoded.pills) == "table" and decoded.pills or {}) do
    if type(row) == "table" and type(row.id) == "number" then
      if row.times == nil then
        row.times = { legacyTime }
      end
      local p = validPill(row)
      if p then
        p.id = row.id
        p.anchor = if type(row.anchor) == "string" and noonTime(row.anchor) then row.anchor else today()
        table.insert(data.pills, p)
        maxId = math.max(maxId, p.id)
      end
    end
  end
  -- never reuse an id: remove/swap act on the first pill with a matching id
  data.nextId = math.max(tonumber(decoded.nextId) or 0, maxId + 1)
  data.remind = validRemind(decoded.remind) or table.clone(DEFAULT_REMIND)
  if decoded.day == today() and type(decoded.taken) == "table" then
    for k, v in pairs(decoded.taken) do
      if type(k) == "string" and v == true then
        data.taken[k] = true
      end
    end
  elseif decoded.takenDate == today() then
    -- v1 "taken today": mark every slot of today taken
    for _, p in ipairs(data.pills) do
      for _, t in ipairs(p.times) do
        data.taken[slotKey(p.id, t)] = true
      end
    end
  end
  data.day = today()
end

-- ── state ────────────────────────────────────────────────────────────────

-- Today's slots: { {pill, time, key, taken, due} }, sorted by time.
local function todaySlots()
  local date, now = today(), nowHHMM()
  local slots = {}
  for _, p in ipairs(data.pills) do
    if isScheduled(p, date) then
      for _, t in ipairs(p.times) do
        local key = slotKey(p.id, t)
        table.insert(slots, { pill = p, time = t, key = key, taken = data.taken[key] == true, due = t <= now })
      end
    end
  end
  table.sort(slots, function(a, b)
    return a.time < b.time
  end)
  return slots
end

local function overdueCount(): number
  local n = 0
  for _, s in ipairs(todaySlots()) do
    if s.due and not s.taken then
      n += 1
    end
  end
  return n
end

local function publish()
  local date = today()
  local rows, pending = {}, 0
  for _, p in ipairs(data.pills) do
    local scheduled = isScheduled(p, date)
    local slots = {}
    if scheduled then
      for _, t in ipairs(p.times) do
        local taken = data.taken[slotKey(p.id, t)] == true
        if not taken then
          pending += 1
        end
        table.insert(slots, { time = t, taken = taken, due = t <= nowHHMM() })
      end
    end
    table.insert(rows, {
      id = p.id,
      name = p.name,
      unit = p.unit,
      dose = p.dose,
      doseB = p.doseB,
      alt = p.alt,
      sched = p.sched,
      every = p.every,
      days = p.days,
      times = p.times,
      scheduledToday = scheduled,
      todayDose = doseFor(p, date),
      slots = slots,
    })
  end
  local overdue = overdueCount()
  publishedSig = `{date}|{overdue}`
  noctalia.state.set("pill.state", { pills = rows, overdue = overdue, pending = pending, remind = data.remind })
end

local function findPill(id)
  for i, p in ipairs(data.pills) do
    if p.id == id then
      return p, i
    end
  end
  return nil, nil
end

-- Mark the overdue slots taken; if none is overdue, the next upcoming time's slots (took early).
local function takeDue(): boolean
  local slots, changed = todaySlots(), false
  for _, s in ipairs(slots) do
    if s.due and not s.taken then
      data.taken[s.key], changed = true, true
    end
  end
  if changed then
    return true
  end
  local nextTime = nil
  for _, s in ipairs(slots) do
    if not s.taken and (nextTime == nil or s.time == nextTime) then
      nextTime = s.time
      data.taken[s.key], changed = true, true
    end
  end
  return changed
end

-- Returns true when data changed.
local function apply(cmd): boolean
  local op = cmd.op
  if op == "add" then
    local p = validPill(cmd)
    if p == nil then
      return false
    end
    p.id, p.anchor = data.nextId, today() -- today takes the first dose
    table.insert(data.pills, p)
    data.nextId += 1
  elseif op == "edit" then
    local old, i = findPill(cmd.id)
    local p = validPill(cmd)
    if old == nil or p == nil then
      return false
    end
    p.id = old.id
    -- keep the cycle unless its kind changed; then it restarts today
    local sameCycle = p.sched == old.sched and p.alt == old.alt and p.every == old.every
    p.anchor = if sameCycle then old.anchor else today()
    data.pills[i] = p
  elseif op == "remove" then
    local _, i = findPill(cmd.id)
    if i == nil then
      return false
    end
    table.remove(data.pills, i)
  elseif op == "swap" then
    local p = findPill(cmd.id)
    if p == nil or not p.alt then
      return false
    end
    p.anchor = shiftDate(p.anchor, 1)
  elseif op == "mark" then
    local p = findPill(cmd.id)
    local t = normTime(cmd.time)
    if p == nil or t == nil or not table.find(p.times, t) or not isScheduled(p, today()) then
      return false
    end
    local key = slotKey(p.id, t)
    data.taken[key] = if data.taken[key] then nil else true
  elseif op == "take" then
    return takeDue()
  elseif op == "untake" then
    if next(data.taken) == nil then
      return false
    end
    data.taken = {}
  elseif op == "settings" then
    local r = validRemind(cmd)
    if r == nil then
      return false
    end
    data.remind = r
  else
    return false
  end
  return true
end

local function handle(cmd)
  local snapshot = noctalia.json.encode(data)
  if not apply(cmd) then
    return
  end
  if not save() and snapshot then
    -- the change is not on disk: roll it back so the UI never shows unsaved data
    local restored = noctalia.json.decode(snapshot)
    if type(restored) == "table" then
      data = restored
    end
  end
  lastRemindAt = 0 -- re-evaluate reminders right away with the new data
  publish()
end

noctalia.state.watch("pill.cmd", function(cmd)
  if type(cmd) == "table" then
    handle(cmd)
    noctalia.state.set("pill.cmd", nil)
  end
end)

-- CLI / keybind: noctalia msg plugin halti/pill-tracker:service all take|untake
-- or: ... all cmd '{"op":"add","name":"X","dose":"1","unit":"mg","times":["09:00"]}'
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
  local overdue = {}
  for _, s in ipairs(todaySlots()) do
    if s.due and not s.taken then
      table.insert(overdue, `{s.pill.name} {doseFor(s.pill, today())} {s.pill.unit} ({s.time})`)
    end
  end
  if #overdue > lastOverdue then
    lastRemindAt = 0 -- a new slot just became due: remind now, not at the next repeat
  end
  lastOverdue = #overdue
  if not data.remind.enabled or #overdue == 0 then
    return
  end
  local since = os.time() - lastRemindAt
  -- since < 0: the clock was set back; don't stay silent until it catches up
  if since >= 0 and since < data.remind.every * 60 then
    return
  end
  lastRemindAt = os.time()
  noctalia.notify(noctalia.tr("title"), noctalia.tr("notifications.remind", { list = table.concat(overdue, ", ") }))
end

function update()
  if data.day ~= today() then
    -- new day: all slots open again
    data.day, data.taken = today(), {}
    save()
    lastRemindAt, lastOverdue = 0, 0
  end
  if `{today()}|{overdueCount()}` ~= publishedSig then
    publish() -- a slot became due (dot turns red) or the date changed
  end
  maybeRemind()
end

load()
publish()
