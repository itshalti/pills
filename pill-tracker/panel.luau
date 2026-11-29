--!nonstrict
-- Pill Tracker panel: list of pills, a form to create one (second dose field
-- appears when alternating is on), and one button to mark today's pills taken / undo.

local pills = {}
local taken = false
local remind = { enabled = true, hour = 9, minute = 0, every = 30 }

local view = "list" -- "list" | "settings"
local sdraft = { enabled = true, time = "09:00", every = "30" }
local settingsKey = 0

local draft = { name = "", dose = "", doseB = "", unit = "mg", alt = false }
local formKey = 0 -- bumped after create so inputs reset to the empty draft
local showForm = false -- form opens only from the "New pill" button

local function cmd(c)
  noctalia.state.set("pill.cmd", c)
end

local function trim(s)
  return noctalia.string.trim(s or "")
end

local function pillCard(pill)
  local doses = if pill.alt
    then noctalia.tr("panel.doses_alt", { a = pill.dose, b = pill.doseB, unit = pill.unit })
    else `{pill.dose} {pill.unit}`
  return ui.row({
    key = `pill-{pill.id}`,
    gap = 6,
    align = "center",
    paddingV = 6,
    paddingH = 8,
    fill = "surface_container/0.35",
    radius = 8,
  }, {
    ui.column({ flexGrow = 1, gap = 1 }, {
      ui.label({ text = pill.name, fontWeight = "bold", fontSize = 13 }),
      ui.label({
        text = noctalia.tr("panel.today", { dose = pill.todayDose or "", unit = pill.unit or "" }),
        fontSize = 12,
      }),
      ui.label({ text = doses, fontSize = 10, color = "on_surface_variant", visible = pill.alt }),
    }),
    ui.button({
      glyph = "arrows-exchange",
      variant = "ghost",
      controlSize = "sm",
      visible = pill.alt,
      tooltip = noctalia.tr("panel.swap"),
      onClick = function()
        cmd({ op = "swap", id = pill.id })
      end,
    }),
    ui.button({
      glyph = "trash",
      variant = "ghost",
      controlSize = "sm",
      tooltip = noctalia.tr("panel.remove"),
      onClick = function()
        cmd({ op = "remove", id = pill.id })
      end,
    }),
  })
end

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

local function createForm()
  if not showForm then
    return ui.button({
      text = noctalia.tr("panel.new_pill"),
      glyph = "plus",
      variant = "outline",
      onClick = function()
        showForm = true
        render()
      end,
    })
  end
  local rows = {
    ui.row({ align = "center" }, {
      ui.label({ text = noctalia.tr("panel.new_pill"), fontWeight = "bold", fontSize = 13, flexGrow = 1 }),
      ui.button({
        glyph = "x",
        variant = "ghost",
        controlSize = "sm",
        tooltip = noctalia.tr("panel.cancel"),
        onClick = function()
          showForm = false
          render()
        end,
      }),
    }),
    input("name", noctalia.tr("panel.name"), nil),
    ui.row({ gap = 6, align = "center" }, {
      input("dose", if draft.alt then noctalia.tr("panel.dose_a") else noctalia.tr("panel.dose"), nil),
      input("unit", noctalia.tr("panel.unit"), 70),
    }),
    ui.row({ gap = 6, align = "center" }, {
      ui.toggle({
        key = `alt-{formKey}`,
        checked = draft.alt,
        onChange = function(value)
          draft.alt = not draft.alt -- flip our own state; the callback value wasn't reliable
          render() -- show / hide the second dose field
        end,
      }),
      ui.label({ text = noctalia.tr("panel.alternate"), fontSize = 12, flexGrow = 1 }),
    }),
  }
  if draft.alt then
    table.insert(rows, input("doseB", noctalia.tr("panel.dose_b"), nil))
  end
  table.insert(rows, ui.button({
    text = noctalia.tr("panel.create"),
    glyph = "plus",
    variant = "outline",
    onClick = "onCreate",
  }))
  return ui.column({ gap = 6, padding = 8, fill = "surface_container/0.35", radius = 8 }, rows)
end

function onCreate()
  local name, dose, doseB = trim(draft.name), trim(draft.dose), trim(draft.doseB)
  if name == "" or dose == "" or (draft.alt and doseB == "") then
    noctalia.notifyError(noctalia.tr("title"), noctalia.tr("panel.fill_all"))
    return
  end
  cmd({ op = "add", name = name, dose = dose, doseB = doseB, unit = trim(draft.unit), alt = draft.alt })
  draft = { name = "", dose = "", doseB = "", unit = draft.unit, alt = false }
  formKey += 1
  showForm = false
  render()
end

local function openSettings()
  sdraft = {
    enabled = remind.enabled ~= false,
    time = string.format("%02d:%02d", remind.hour or 9, remind.minute or 0),
    every = tostring(remind.every or 30),
  }
  settingsKey += 1
  view = "settings"
  render()
end

function onSaveSettings()
  local h, m = string.match(trim(sdraft.time), "^(%d%d?):(%d%d)$")
  local every = tonumber(trim(sdraft.every))
  h, m = tonumber(h), tonumber(m)
  if h == nil or h > 23 or m > 59 or every == nil or every < 5 or every > 240 then
    noctalia.notifyError(noctalia.tr("title"), noctalia.tr("settings.invalid"))
    return
  end
  cmd({ op = "settings", enabled = sdraft.enabled, hour = h, minute = m, every = math.floor(every) })
  view = "list"
  render()
end

local function settingsView()
  local function row(label, control)
    return ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = label, fontSize = 12, flexGrow = 1 }),
      control,
    })
  end
  return ui.column({ gap = 10, padding = 8, fill = "surface_container/0.35", radius = 8 }, {
    row(noctalia.tr("settings.enabled"), ui.toggle({
      key = `s-enabled-{settingsKey}`,
      checked = sdraft.enabled,
      onChange = function(_value)
        sdraft.enabled = not sdraft.enabled
        render()
      end,
    })),
    row(noctalia.tr("settings.time"), ui.input({
      key = `s-time-{settingsKey}`,
      value = sdraft.time,
      placeholder = "09:00",
      width = 80,
      onChange = function(value)
        sdraft.time = value
      end,
      onSubmit = "onSaveSettings",
    })),
    row(noctalia.tr("settings.every"), ui.input({
      key = `s-every-{settingsKey}`,
      value = sdraft.every,
      placeholder = "30",
      width = 80,
      onChange = function(value)
        sdraft.every = value
      end,
      onSubmit = "onSaveSettings",
    })),
    ui.label({ text = noctalia.tr("settings.hint"), fontSize = 10, color = "on_surface_variant", maxLines = 3 }),
    ui.row({ gap = 6 }, {
      ui.button({
        text = noctalia.tr("panel.cancel"),
        variant = "ghost",
        flexGrow = 1,
        onClick = function()
          view = "list"
          render()
        end,
      }),
      ui.button({ text = noctalia.tr("settings.save"), glyph = "check", variant = "primary", flexGrow = 1, onClick = "onSaveSettings" }),
    }),
  })
end

function render()
  if view == "settings" then
    panel.render(ui.column({ flexGrow = 1, gap = 10, padding = 10 }, {
      ui.row({ align = "center", gap = 6 }, {
        ui.button({
          glyph = "arrow-left",
          variant = "ghost",
          controlSize = "sm",
          onClick = function()
            view = "list"
            render()
          end,
        }),
        ui.label({ text = noctalia.tr("panel.settings"), fontSize = 16, fontWeight = "bold", flexGrow = 1 }),
      }),
      settingsView(),
    }))
    return
  end
  local list = {}
  if #pills == 0 then
    table.insert(list, ui.label({ text = noctalia.tr("panel.empty"), color = "on_surface_variant", fontSize = 12 }))
  end
  for _, p in ipairs(pills) do
    table.insert(list, pillCard(p))
  end
  table.insert(list, createForm())

  panel.render(ui.column({ flexGrow = 1, gap = 10, padding = 10 }, {
    ui.row({ align = "center", gap = 6 }, {
      ui.glyph({ name = "pill", size = 18 }),
      ui.label({ text = noctalia.tr("title"), fontSize = 16, fontWeight = "bold", flexGrow = 1 }),
      ui.button({
        glyph = "settings",
        variant = "ghost",
        controlSize = "sm",
        tooltip = noctalia.tr("panel.settings"),
        onClick = openSettings,
      }),
      ui.button({
        glyph = "x",
        variant = "ghost",
        controlSize = "sm",
        onClick = function()
          panel.close()
        end,
      }),
    }),
    ui.scroll({ flexGrow = 1, gap = 8 }, list),
    if taken
      then ui.button({
        text = noctalia.tr("panel.untake"),
        glyph = "arrow-back-up",
        variant = "outline",
        onClick = function()
          cmd({ op = "untake" })
        end,
      })
      else ui.button({
        text = noctalia.tr("panel.take"),
        glyph = "check",
        variant = "primary",
        enabled = #pills > 0,
        onClick = function()
          cmd({ op = "take" })
        end,
      }),
  }))
end

local function apply(state)
  pills = type(state) == "table" and type(state.pills) == "table" and state.pills or {}
  taken = type(state) == "table" and state.taken == true
  if type(state) == "table" and type(state.remind) == "table" then
    remind = state.remind
  end
end

function onOpen(_context)
  showForm = false
  view = "list"
  apply(noctalia.state.get("pill.state"))
  render()
end

noctalia.state.watch("pill.state", function(state)
  apply(state)
  render()
end)
