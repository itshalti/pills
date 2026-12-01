--!nonstrict
-- Pill Tracker bar widget: white = no pills, red = an intake time has come and isn't marked,
-- green = nothing overdue. Left click opens the panel, middle click marks due pills taken.

local RED = "#e5484d"
local GREEN = "#30a46c"
local WHITE = "#ffffff" -- no pills set

local function apply(state)
  local s = if type(state) == "table" then state else {}
  local pills = if type(s.pills) == "table" then s.pills else {}
  local overdue = tonumber(s.overdue) or 0
  barWidget.setGlyph("circle-filled")
  -- "script" mode = raw hex, not a theme role
  barWidget.setGlyphColor(if #pills == 0 then WHITE elseif overdue > 0 then RED else GREEN, "script")

  local lines = {}
  for _, p in ipairs(pills) do
    for _, slot in ipairs(p.slots or {}) do
      table.insert(lines, `{if slot.taken then "✓" else "○"} {slot.time}  {p.name} {p.todayDose} {p.unit}`)
    end
  end
  table.sort(lines, function(a, b)
    return string.sub(a, 5) < string.sub(b, 5) -- by time, after the mark
  end)
  local head = if #pills == 0
    then noctalia.tr("tooltip.empty")
    elseif overdue > 0 then noctalia.tr("tooltip.overdue", { n = overdue })
    else noctalia.tr("tooltip.ok")
  barWidget.setTooltip(if #lines > 0 then head .. "\n" .. table.concat(lines, "\n") else head)
end

noctalia.state.watch("pill.state", apply)

function onClick()
  noctalia.togglePanel("halti/pill-tracker:panel")
end

function onMiddleClick()
  noctalia.state.set("pill.cmd", { op = "take" })
end

-- watch only fires on later changes, so read the current value once.
apply(noctalia.state.get("pill.state"))
