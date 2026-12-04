local M = {}

M.PLUGIN_ID = "gluow3377/xbps-notify"
M.PANEL_ID = M.PLUGIN_ID .. ":panel"
M.SERVICE_ID = M.PLUGIN_ID .. ":service"

M.STATE_KEY = "status"
M.COMMAND_KEY = "command"

M.ACTION_UPDATE = "update"
M.ACTION_HOLD = "hold"

M.MAX_LISTED = 200
M.MAX_EXTRAS_LISTED = 50

function M.sendCommand(action, notifyResult)
  noctalia.state.set(M.COMMAND_KEY, { action = action, notify = notifyResult == true })
end

function M.cleanText(text)
  text = text or ""
  if utf8.len(text) ~= nil then
    return text
  end
  return (string.gsub(text, "[^\n]+", function(line)
    if utf8.len(line) ~= nil then
      return line
    end
    return (string.gsub(line, "[\128-\255]", "?"))
  end))
end

function M.splitPkgver(pkgver)
  local name, version = string.match(pkgver, "^(.+)%-([^%-]+)$")
  if name == nil then
    return pkgver, ""
  end
  return name, version
end

function M.parseTransaction(stdout)
  local entries = {}
  for line in string.gmatch(stdout or "", "[^\n]+") do
    local pkgver, action, download = string.match(line, "^(%S+) (%S+) %S+ .- %d+ (%d+)%s*$")
    if pkgver ~= nil then
      local name, version = M.splitPkgver(pkgver)
      table.insert(entries, {
        name = name,
        version = version,
        action = action,
        downloadSize = tonumber(download) or 0,
      })
    end
  end
  return entries
end

function M.parseInstalled(stdout, wanted)
  local installed = {}
  for line in string.gmatch(stdout or "", "[^\n]+") do
    local pkgver, description = string.match(line, "^%S%S +(%S+) *(.*)$")
    if pkgver ~= nil then
      local name, version = M.splitPkgver(pkgver)
      if wanted[name] then
        installed[name] = { version = version, description = description }
      end
    end
  end
  return installed
end

function M.errorLines(stderr)
  local lines = {}
  for line in string.gmatch(stderr or "", "[^\n]+") do
    local message = string.match(line, "^ERROR: *(.-) *$")
    if message ~= nil and message ~= "" then
      table.insert(lines, message)
    end
  end
  return lines
end

function M.lastLine(text)
  local last = nil
  for line in string.gmatch(text or "", "[^\n]+") do
    local trimmed = string.match(line, "^%s*(.-)%s*$")
    if trimmed ~= "" then
      last = trimmed
    end
  end
  return last
end

function M.compileIgnoreList(list)
  local patterns = {}
  for _, item in ipairs(list or {}) do
    local trimmed = string.match(item, "^%s*(.-)%s*$")
    if trimmed ~= "" then
      local escaped = string.gsub(trimmed, "[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0")
      escaped = string.gsub(escaped, "%*", ".*")
      table.insert(patterns, "^" .. escaped .. "$")
    end
  end
  return patterns
end

function M.isIgnored(name, patterns)
  for _, pattern in ipairs(patterns) do
    if string.match(name, pattern) then
      return true
    end
  end
  return false
end

local UNIT_KEYS = { "units.b", "units.kib", "units.mib", "units.gib", "units.tib" }

function M.formatBytes(bytes)
  local value = bytes or 0
  local index = 1
  while value >= 1024 and index < #UNIT_KEYS do
    value /= 1024
    index += 1
  end
  local unit = noctalia.tr(UNIT_KEYS[index])
  if index == 1 then
    return string.format("%d %s", value, unit)
  end
  local number = string.gsub(string.format("%.1f", value), "%.", noctalia.tr("units.decimal"))
  return number .. " " .. unit
end

local function pluralForm(count)
  local n = math.abs(math.floor(count))
  if noctalia.tr("plural_rule") == "east_slavic" then
    local mod10, mod100 = n % 10, n % 100
    if mod10 == 1 and mod100 ~= 11 then
      return "one"
    elseif mod10 >= 2 and mod10 <= 4 and (mod100 < 12 or mod100 > 14) then
      return "few"
    end
    return "many"
  end
  return if n == 1 then "one" else "other"
end

function M.trn(key, count, subst)
  local values = { count = count }
  for k, v in pairs(subst or {}) do
    values[k] = v
  end
  return noctalia.tr(key .. "." .. pluralForm(count), values)
end

function M.versionChange(pkg)
  if pkg.oldVersion ~= nil and pkg.oldVersion ~= "" then
    return pkg.oldVersion .. " → " .. pkg.version
  end
  return pkg.version
end

function M.namesSummary(packages, total, limit)
  local names = {}
  for i = 1, math.min(limit, #packages) do
    table.insert(names, packages[i].name)
  end
  local text = table.concat(names, ", ")
  if total > #names then
    text ..= " " .. noctalia.tr("summary.more", { count = total - #names })
  end
  return text
end

function M.formatClock(unixSeconds)
  return noctalia.formatTime(noctalia.timeFormat(), unixSeconds)
end

function M.shellQuote(text)
  return "'" .. (string.gsub(text, "'", "'\\''")) .. "'"
end

function M.upgradeCommand(elevate, xbpsFirst)
  if xbpsFirst then
    return `{elevate} xbps-install -Su xbps && {elevate} xbps-install -u`
  end
  return `{elevate} xbps-install -Su`
end

function M.terminalScript(command, texts)
  local recheck = `noctalia msg plugin {M.SERVICE_ID} all check after-update >/dev/null 2>&1`
  return table.concat({
    `printf '\\033]0;%s\\007' {M.shellQuote(texts.title)}`,
    command,
    "rc=$?",
    recheck,
    "echo",
    `if [ "$rc" -eq 0 ]; then echo {M.shellQuote(texts.done)}; else echo {M.shellQuote(texts.failed)}; fi`,
    `printf '%s ' {M.shellQuote(texts.close)}`,
    "read -r _xbps_notify_key",
  }, "; ")
end

return M
