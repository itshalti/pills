--!nonstrict
-- Pill Tracker bar widget: dot is red until today's pills are marked taken, then green.

local RED = "#e5484d"
local GREEN = "#30a46c"
local WHITE = "#ffffff" -- no pills set

local function apply(state)
  local taken = type(state) == "table" and state.taken == true
  local pills = type(state) == "table" and type(state.pills) == "table" and state.pills or {}
  barWidget.setGlyph("circle-filled")
  barWidget.setGlyphColor(if #pills == 0 then WHITE elseif taken then GREEN else RED, "script") -- "script" mode = raw hex, not a theme role
  local parts = {}
  for _, p in ipairs(pills) do
    table.insert(parts, `{p.name} {p.todayDose} {p.unit}`)
  end
  local list = if #parts > 0 then table.concat(parts, "\n") else noctalia.tr("tooltip.empty")
  barWidget.setTooltip((if taken then noctalia.tr("tooltip.taken") else noctalia.tr("tooltip.not_taken")) .. "\n" .. list)
end

noctalia.state.watch("pill.state", apply)

function onClick()
  noctalia.togglePanel("halti/pill-tracker:panel")
end

-- watch only fires on later changes, so read the current value once.
apply(noctalia.state.get("pill.state"))
