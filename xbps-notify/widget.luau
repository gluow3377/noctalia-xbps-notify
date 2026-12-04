local shared = require("./shared.luau")

local TOOLTIP_PACKAGES = 8

local status = noctalia.state.get(shared.STATE_KEY)

local function row(key, value)
  return { key = key, value = value }
end

local function tooltipRows(s)
  local rows = {}
  if s.phase == "checking" then
    table.insert(rows, row(noctalia.tr("tooltip.status"), noctalia.tr("status.checking")))
  end

  if s.count > 0 then
    table.insert(rows, row(noctalia.tr("tooltip.updates"), tostring(s.count)))
    if s.downloadSize > 0 then
      table.insert(rows, row(noctalia.tr("tooltip.download"), shared.formatBytes(s.downloadSize)))
    end
    local shown = math.min(TOOLTIP_PACKAGES, #s.packages)
    for i = 1, shown do
      local pkg = s.packages[i]
      table.insert(rows, row(pkg.name, shared.versionChange(pkg)))
    end
    if s.count > shown then
      table.insert(rows, row("…", noctalia.tr("summary.more", { count = s.count - shown })))
    end
    if s.xbpsFirst then
      table.insert(rows, row("xbps", noctalia.tr("tooltip.xbps_first")))
    end
  elseif s.phase ~= "checking" and s.error == nil then
    table.insert(rows, row(noctalia.tr("tooltip.status"), noctalia.tr("status.up_to_date")))
  end

  if s.error ~= nil then
    table.insert(rows, row(noctalia.tr("tooltip.error"), s.error))
  elseif #s.warnings > 0 then
    table.insert(rows, row(noctalia.tr("tooltip.warning"), s.warnings[1]))
  end
  if s.checkedAt ~= nil and s.checkedAt > 0 then
    table.insert(rows, row(noctalia.tr("tooltip.checked"), shared.formatClock(s.checkedAt)))
  end
  return rows
end

local function view()
  local glyph = noctalia.getConfig("glyph")
  if glyph == nil or glyph == "" then
    glyph = "package"
  end

  if status == nil or (not status.hasResult and status.phase ~= "unsupported" and status.phase ~= "error") then
    return glyph, "on_surface", "", noctalia.tr("status.checking"), true
  end

  if status.phase == "unsupported" or not status.hasResult then
    return "alert-triangle", "error", "", status.error or noctalia.tr("status.unsupported"), true
  end

  if status.count > 0 then
    return glyph, "primary", tostring(status.count), tooltipRows(status), true
  end

  local failed = status.error ~= nil
  local visible = failed or noctalia.getConfig("hide_when_updated") ~= true
  return glyph, (if failed then "error" else "on_surface"), "", tooltipRows(status), visible
end

local function render()
  local glyph, color, text, tooltip, visible = view()
  barWidget.setVisible(visible)
  barWidget.setGlyph(glyph)
  barWidget.setGlyphColor(color)
  barWidget.setText(text)
  barWidget.setTooltip(tooltip)
end

noctalia.state.watch(shared.STATE_KEY, function(value)
  status = value
  render()
end)

function update()
  render()
end

function onClick()
  noctalia.togglePanel(shared.PANEL_ID)
end

function onRightClick()
  shared.sendCommand("check", true)
end

noctalia.setUpdateInterval(60000)
render()
