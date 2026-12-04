--!nonstrict
-- Pill Tracker panel: pill cards with one mark button per intake time, a create/edit form
-- (times, schedule, alternating dose), reminder settings, and a "took my pills" button.
-- All changes go to the service through pill.cmd; this file keeps only drafts and view state.

local pills = {}
local overdue, pending = 0, 0
local remind = { enabled = true, every = 30 }

local view = "list" -- "list" | "form" | "settings"
local pendingDelete = nil -- pill id waiting for delete confirmation
local formKey = 0 -- bumped to reset input widgets to the draft

local SCHEDS = { "daily", "every", "weekdays" }

local function emptyDraft(unit)
  return { id = nil, name = "", dose = "", doseB = "", unit = unit or noctalia.tr("panel.default_unit"), alt = false, times = "09:00", sched = 1, every = "2", days = {} }
end
local draft = emptyDraft()
local sdraft = { enabled = true, every = "30" }

local function cmd(c)
  noctalia.state.set("pill.cmd", c)
end

local function trim(s)
  return noctalia.string.trim(s or "")
end

local function tr(key, args)
  return noctalia.tr(key, args)
end

local render -- assigned at the bottom; callbacks above only call it later

-- ── list ─────────────────────────────────────────────────────────────────

local function scheduleText(p)
  local s
  if p.sched == "every" then
    s = tr("sched_text.every", { n = p.every })
  elseif p.sched == "weekdays" then
    local names = {}
    for _, d in ipairs(p.days or {}) do
      table.insert(names, tr(`days.{d}`))
    end
    s = table.concat(names, ", ")
  else
    s = if p.alt then tr("panel.doses_alt", { a = p.dose, b = p.doseB, unit = p.unit }) else tr("sched.daily")
  end
  return `{s} · {table.concat(p.times or {}, ", ")}`
end

local function slotButton(p, s)
  return ui.button({
    key = `slot-{p.id}-{s.time}`,
    text = s.time,
    glyph = if s.taken then "check" else nil,
    controlSize = "sm",
    variant = if s.taken then "primary" elseif s.due then "destructive" else "outline",
    tooltip = if s.taken then tr("panel.unmark") else tr("panel.mark"),
    onClick = function()
      cmd({ op = "mark", id = p.id, time = s.time })
    end,
  })
end

local function startEdit(p)
  draft = {
    id = p.id,
    name = p.name,
    dose = p.dose,
    doseB = p.doseB or "",
    unit = p.unit,
    alt = p.alt == true,
    times = table.concat(p.times or {}, ", "),
    sched = table.find(SCHEDS, p.sched) or 1,
    every = tostring(p.every or 2),
    days = {},
  }
  for _, d in ipairs(p.days or {}) do
    draft.days[d] = true
  end
  formKey += 1
  view = "form"
  render()
end

local function pillCard(p)
  local trailing
  if pendingDelete == p.id then
    trailing = ui.row({ gap = 2, align = "center" }, {
      ui.button({
        glyph = "check",
        variant = "destructive",
        controlSize = "sm",
        tooltip = tr("panel.delete_confirm", { name = p.name }),
        onClick = function()
          pendingDelete = nil
          cmd({ op = "remove", id = p.id })
        end,
      }),
      ui.button({
        glyph = "x",
        variant = "ghost",
        controlSize = "sm",
        tooltip = tr("panel.cancel"),
        onClick = function()
          pendingDelete = nil
          render()
        end,
      }),
    })
  else
    trailing = ui.row({ gap = 2, align = "center" }, {
      ui.button({
        glyph = "arrows-exchange",
        variant = "ghost",
        controlSize = "sm",
        visible = p.alt == true,
        tooltip = tr("panel.swap"),
        onClick = function()
          cmd({ op = "swap", id = p.id })
        end,
      }),
      ui.button({
        glyph = "pencil",
        variant = "ghost",
        controlSize = "sm",
        tooltip = tr("panel.edit"),
        onClick = function()
          startEdit(p)
        end,
      }),
      ui.button({
        glyph = "trash",
        variant = "ghost",
        controlSize = "sm",
        tooltip = tr("panel.remove"),
        onClick = function()
          pendingDelete = p.id
          render()
        end,
      }),
    })
  end

  local body = {
    ui.label({ text = p.name, fontWeight = "bold", fontSize = 13 }),
    ui.label({
      text = if p.scheduledToday
        then tr("panel.today", { dose = p.todayDose or "", unit = p.unit or "" })
        else tr("panel.not_today"),
      fontSize = 12,
      color = if p.scheduledToday then nil else "on_surface_variant",
    }),
    ui.label({ text = scheduleText(p), fontSize = 10, color = "on_surface_variant", maxLines = 2 }),
  }
  if p.scheduledToday and #(p.slots or {}) > 0 then
    local chips = {}
    for _, s in ipairs(p.slots) do
      table.insert(chips, slotButton(p, s))
    end
    table.insert(body, ui.row({ gap = 4 }, chips))
  end

  return ui.row({
    key = `pill-{p.id}`,
    gap = 6,
    align = "center",
    paddingV = 6,
    paddingH = 8,
    fill = "surface_container/0.35",
    radius = 8,
  }, {
    ui.column({ flexGrow = 1, gap = 3 }, body),
    trailing,
  })
end

-- ── form ─────────────────────────────────────────────────────────────────

local function input(key, placeholder, width)
  return ui.input({
    key = `{key}-{formKey}`,
    value = draft[key],
    placeholder = placeholder,
    width = width,
    flexGrow = if width == nil then 1 else nil,
    onChange = function(value)
      draft[key] = value
    end,
  })
end

local function labeled(text, control)
  return ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = text, fontSize = 12, flexGrow = 1 }),
    control,
  })
end

function onSubmitForm()
  local times = {}
  for t in string.gmatch(draft.times or "", "[^,%s]+") do
    table.insert(times, t)
  end
  local days = {}
  for d = 1, 7 do
    if draft.days[d] then
      table.insert(days, d)
    end
  end
  local sched = SCHEDS[draft.sched] or "daily"
  local every = tonumber(trim(draft.every))
  local ok = trim(draft.name) ~= "" and trim(draft.dose) ~= "" and #times > 0
  for _, t in ipairs(times) do
    local h, m = string.match(t, "^(%d%d?):(%d%d)$")
    if h == nil or tonumber(h) > 23 or tonumber(m) > 59 then
      ok = false
    end
  end
  if sched == "daily" and draft.alt and trim(draft.doseB) == "" then
    ok = false
  elseif sched == "every" and (every == nil or every < 2 or every > 365) then
    ok = false
  elseif sched == "weekdays" and #days == 0 then
    ok = false
  end
  if not ok then
    noctalia.notifyError(tr("title"), tr("panel.fill_all"))
    return
  end
  cmd({
    op = if draft.id then "edit" else "add",
    id = draft.id,
    name = trim(draft.name),
    dose = trim(draft.dose),
    doseB = trim(draft.doseB),
    unit = trim(draft.unit),
    alt = sched == "daily" and draft.alt,
    times = times,
    sched = sched,
    every = every,
    days = days,
  })
  draft = emptyDraft(draft.unit)
  formKey += 1
  view = "list"
  render()
end

local function formView()
  local sched = SCHEDS[draft.sched] or "daily"
  local rows = {
    input("name", tr("panel.name"), nil),
    ui.row({ gap = 6, align = "center" }, {
      input("dose", if draft.alt and sched == "daily" then tr("panel.dose_a") else tr("panel.dose"), nil),
      input("unit", tr("panel.unit"), 80),
    }),
    labeled(tr("panel.times"), input("times", "09:00, 21:00", 140)),
    labeled(tr("panel.schedule"), ui.select({
      key = `sched-{formKey}`,
      width = 170,
      options = { tr("sched.daily"), tr("sched.every"), tr("sched.weekdays") },
      selectedIndex = draft.sched - 1,
      onChange = function(index, _text)
        draft.sched = (tonumber(index) or 0) + 1
        render()
      end,
    })),
  }
  if sched == "daily" then
    table.insert(rows, ui.row({ gap = 6, align = "center" }, {
      ui.toggle({
        key = `alt-{formKey}`,
        checked = draft.alt,
        onChange = function(_value)
          draft.alt = not draft.alt -- flip our own state; the callback value isn't reliable
          render()
        end,
      }),
      ui.label({ text = tr("panel.alternate"), fontSize = 12, flexGrow = 1 }),
    }))
    if draft.alt then
      table.insert(rows, input("doseB", tr("panel.dose_b"), nil))
    end
  elseif sched == "every" then
    table.insert(rows, labeled(tr("panel.every_n"), input("every", "2", 80)))
  else
    local buttons = {}
    for d = 1, 7 do
      table.insert(buttons, ui.button({
        key = `day-{d}-{formKey}`,
        text = tr(`days.{d}`),
        controlSize = "sm",
        flexGrow = 1,
        variant = if draft.days[d] then "primary" else "outline",
        onClick = function()
          draft.days[d] = not draft.days[d] or nil
          render()
        end,
      }))
    end
    table.insert(rows, ui.row({ gap = 3 }, buttons))
  end
  table.insert(rows, ui.label({ text = tr("panel.times_hint"), fontSize = 10, color = "on_surface_variant", maxLines = 2 }))
  table.insert(rows, ui.row({ gap = 6 }, {
    ui.button({
      text = tr("panel.cancel"),
      variant = "ghost",
      flexGrow = 1,
      onClick = function()
        draft = emptyDraft(draft.unit)
        view = "list"
        render()
      end,
    }),
    ui.button({
      text = if draft.id then tr("panel.save") else tr("panel.create"),
      glyph = if draft.id then "check" else "plus",
      variant = "primary",
      flexGrow = 1,
      onClick = "onSubmitForm",
    }),
  }))
  return ui.column({ gap = 8, padding = 8, fill = "surface_container/0.35", radius = 8 }, rows)
end

-- ── settings ─────────────────────────────────────────────────────────────

function onSaveSettings()
  local every = tonumber(trim(sdraft.every))
  if every == nil or every < 5 or every > 240 then
    noctalia.notifyError(tr("title"), tr("settings.invalid"))
    return
  end
  cmd({ op = "settings", enabled = sdraft.enabled, every = math.floor(every) })
  view = "list"
  render()
end

local function settingsView()
  return ui.column({ gap = 10, padding = 8, fill = "surface_container/0.35", radius = 8 }, {
    labeled(tr("settings.enabled"), ui.toggle({
      key = `s-enabled-{formKey}`,
      checked = sdraft.enabled,
      onChange = function(_value)
        sdraft.enabled = not sdraft.enabled
        render()
      end,
    })),
    labeled(tr("settings.every"), ui.input({
      key = `s-every-{formKey}`,
      value = sdraft.every,
      placeholder = "30",
      width = 80,
      onChange = function(value)
        sdraft.every = value
      end,
      onSubmit = "onSaveSettings",
    })),
    ui.label({ text = tr("settings.hint"), fontSize = 10, color = "on_surface_variant", maxLines = 3 }),
    ui.row({ gap = 6 }, {
      ui.button({
        text = tr("panel.cancel"),
        variant = "ghost",
        flexGrow = 1,
        onClick = function()
          view = "list"
          render()
        end,
      }),
      ui.button({ text = tr("settings.save"), glyph = "check", variant = "primary", flexGrow = 1, onClick = "onSaveSettings" }),
    }),
  })
end

-- ── layout ───────────────────────────────────────────────────────────────

local function backToList()
  view = "list"
  render()
end

local function header(title, onBack)
  local left = if onBack
    then ui.button({ glyph = "arrow-left", variant = "ghost", controlSize = "sm", onClick = onBack })
    else ui.glyph({ name = "pill", size = 18 })
  return ui.row({ align = "center", gap = 6 }, {
    left,
    ui.label({ text = title, fontSize = 16, fontWeight = "bold", flexGrow = 1 }),
    ui.button({
      glyph = "settings",
      variant = "ghost",
      controlSize = "sm",
      visible = view == "list",
      tooltip = tr("panel.settings"),
      onClick = function()
        sdraft = { enabled = remind.enabled ~= false, every = tostring(remind.every or 30) }
        formKey += 1
        view = "settings"
        render()
      end,
    }),
    ui.button({
      glyph = "x",
      variant = "ghost",
      controlSize = "sm",
      onClick = function()
        panel.close()
      end,
    }),
  })
end

render = function()
  if view == "settings" then
    panel.render(ui.column({ flexGrow = 1, gap = 10, padding = 10 }, { header(tr("panel.settings"), backToList), settingsView() }))
    return
  elseif view == "form" then
    local title = if draft.id then tr("panel.edit_pill") else tr("panel.new_pill")
    panel.render(ui.column({ flexGrow = 1, gap = 10, padding = 10 }, {
      header(title, backToList),
      ui.scroll({ flexGrow = 1, gap = 8 }, { formView() }),
    }))
    return
  end

  local list = {}
  if #pills == 0 then
    table.insert(list, ui.label({ text = tr("panel.empty"), color = "on_surface_variant", fontSize = 12 }))
  end
  for _, p in ipairs(pills) do
    table.insert(list, pillCard(p))
  end
  table.insert(list, ui.button({
    text = tr("panel.new_pill"),
    glyph = "plus",
    variant = "outline",
    onClick = function()
      draft = emptyDraft(draft.unit)
      formKey += 1
      view = "form"
      render()
    end,
  }))

  panel.render(ui.column({ flexGrow = 1, gap = 10, padding = 10 }, {
    header(tr("title"), nil),
    ui.scroll({ flexGrow = 1, gap = 8 }, list),
    ui.button({
      text = if pending == 0 and #pills > 0 then tr("panel.all_taken") else tr("panel.take"),
      glyph = "check",
      variant = if overdue > 0 then "primary" else "outline",
      enabled = pending > 0,
      onClick = function()
        cmd({ op = "take" })
      end,
    }),
  }))
end

local function apply(state)
  local s = if type(state) == "table" then state else {}
  pills = if type(s.pills) == "table" then s.pills else {}
  overdue = tonumber(s.overdue) or 0
  pending = tonumber(s.pending) or 0
  if type(s.remind) == "table" then
    remind = s.remind
  end
end

function onOpen(_context)
  view = "list"
  pendingDelete = nil
  apply(noctalia.state.get("pill.state"))
  render()
end

noctalia.state.watch("pill.state", function(state)
  apply(state)
  render()
end)
