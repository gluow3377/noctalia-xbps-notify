local shared = require("./shared.luau")

local status = noctalia.state.get(shared.STATE_KEY)

local function label()
  if status == nil then
    return noctalia.tr("tile.checking")
  end
  if status.phase == "unsupported" then
    return noctalia.tr("tile.unsupported")
  end
  if not status.hasResult then
    return noctalia.tr(if status.phase == "error" then "tile.error" else "tile.checking")
  end
  if status.count > 0 then
    return shared.trn("tile.updates", status.count)
  end
  if status.phase == "checking" then
    return noctalia.tr("tile.checking")
  end
  return noctalia.tr("tile.up_to_date")
end

local function render()
  shortcut.setLabel(label())
  shortcut.setIcon("package")
  shortcut.setActive(status ~= nil and status.hasResult and status.count > 0)
  shortcut.setEnabled(true)
end

noctalia.state.watch(shared.STATE_KEY, function(value)
  status = value
  render()
end)

function onClick()
  noctalia.togglePanel(shared.PANEL_ID)
end

function onRightClick()
  shared.sendCommand("check", true)
end

render()
