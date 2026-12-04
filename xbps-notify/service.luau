local shared = require("./shared.luau")

local TICK_MS = 15000
local DRY_RUN_TIMEOUT_MS = 60000
local QUERY_TIMEOUT_MS = 15000
local STARTUP_DELAY_S = 15
local ERROR_RETRY_S = 300
local CHECK_STALL_S = 150
local PKGDB_DIR = "/var/db/xbps"
local PKGDB_SETTLE_S = 10
local NOTIFY_NAMES = 3
local RENOTIFY_S = 6 * 3600

local status = {
  phase = "pending",
  hasResult = false,
  count = 0,
  packages = {},
  extras = {},
  extrasCount = 0,
  held = 0,
  ignored = 0,
  downloadSize = 0,
  xbpsFirst = false,
  warnings = {},
  error = nil,
  checkedAt = 0,
}

local previous = noctalia.state.get(shared.STATE_KEY)
if type(previous) == "table" and previous.hasResult then
  for key, value in pairs(previous) do
    status[key] = value
  end
  status.phase = if status.error ~= nil then "error" else "idle"
end

local checking = false
local generation = 0
local checkStartedAt = 0
local queued = nil
local failStreak = 0
local nextCheckAt = os.time() + STARTUP_DELAY_S
local lastFinishedAt = nil
local lastDryRun = nil
local syncRepos = noctalia.getConfig("sync_repos") ~= false

local pkgdbPath = nil
local pkgdbMtime = nil
local pkgdbChangedAt = nil

local pending = {}

local announced = noctalia.state.get("announced") or {}
local announcedAt = noctalia.state.get("announcedAt") or 0

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local function publish()
  noctalia.state.set(shared.STATE_KEY, status)
end

local function intervalSeconds()
  local minutes = tonumber(noctalia.getConfig("check_interval")) or 60
  return math.max(0, math.floor(minutes)) * 60
end

local currentInterval = intervalSeconds()

local function scheduleFrom(from, failed)
  local interval = intervalSeconds()
  if interval == 0 then
    nextCheckAt = nil
  elseif failed then
    local backoff = ERROR_RETRY_S * 2 ^ math.max(0, failStreak - 1)
    nextCheckAt = from + math.min(backoff, interval)
  else
    nextCheckAt = from + interval
  end
end

local function announceUpdates()
  local title = tr("notify.title")
  if status.xbpsFirst then
    noctalia.notify(title, tr("notify.xbps_first"))
    return
  end
  local names = shared.namesSummary(status.packages, status.count, NOTIFY_NAMES)
  noctalia.notify(title, shared.trn("notify.body", status.count, { names = names }))
end

local function notifyAfterCheck(opts)
  local current = {}
  local hasNew, stillPending = false, false
  for _, pkg in ipairs(pending) do
    local id = pkg.name .. "@" .. pkg.version
    current[id] = true
    if announced[id] then
      stillPending = true
    else
      hasNew = true
    end
  end
  local now = os.time()

  if opts.manual then
    if status.count > 0 then
      announceUpdates()
    else
      noctalia.notify(tr("notify.title_ok"), tr("status.up_to_date"))
    end
  elseif opts.afterUpdate and status.count == 0 then
    noctalia.notify(tr("notify.title_ok"), tr("notify.upgraded"))
  elseif hasNew
    and (not stillPending or now - announcedAt >= RENOTIFY_S)
    and noctalia.getConfig("notify") ~= false
    and status.count >= (tonumber(noctalia.getConfig("notify_threshold")) or 1)
  then
    announceUpdates()
  else
    if status.count == 0 and next(announced) ~= nil then
      announced = {}
      noctalia.state.set("announced", announced)
    end
    return
  end

  announced = current
  announcedAt = now
  noctalia.state.set("announced", announced)
  noctalia.state.set("announcedAt", announcedAt)
end

local function applyDryRun(raw)
  local ignorePatterns = shared.compileIgnoreList(noctalia.getConfig("ignored_packages"))
  local packages, extras = {}, {}
  local held, ignored, downloadSize = 0, 0, 0
  local xbpsFirst = false

  for _, entry in ipairs(raw.entries) do
    if entry.action == shared.ACTION_HOLD then
      held += 1
    elseif entry.action == shared.ACTION_UPDATE then
      if entry.name == "xbps" then
        xbpsFirst = true
      end
      if shared.isIgnored(entry.name, ignorePatterns) then
        ignored += 1
      else
        local info = raw.installed[entry.name]
        table.insert(packages, {
          name = entry.name,
          version = entry.version,
          oldVersion = info and info.version or "",
          description = info and info.description or "",
          downloadSize = entry.downloadSize,
        })
        downloadSize += entry.downloadSize
      end
    else
      table.insert(extras, { name = entry.name, version = entry.version, action = entry.action })
      downloadSize += entry.downloadSize
    end
  end

  table.sort(packages, function(a, b)
    return a.name < b.name
  end)
  pending = packages

  status.phase = "idle"
  status.hasResult = true
  status.count = #packages
  status.packages = table.move(packages, 1, math.min(#packages, shared.MAX_LISTED), 1, {})
  status.extrasCount = #extras
  status.extras = table.move(extras, 1, math.min(#extras, shared.MAX_EXTRAS_LISTED), 1, {})
  status.held = held
  status.ignored = ignored
  status.downloadSize = downloadSize
  status.xbpsFirst = xbpsFirst
  status.warnings = raw.warnings
  status.error = nil
  status.checkedAt = raw.checkedAt
end

local runCheck

local function finish(opts, failed)
  checking = false
  lastFinishedAt = os.time()
  failStreak = if failed then failStreak + 1 else 0
  scheduleFrom(lastFinishedAt, failed)
  publish()
  if not failed then
    notifyAfterCheck(opts)
  elseif opts.manual then
    noctalia.notifyError(tr("notify.title_error"), status.error)
  end
  if queued ~= nil then
    local followUp = queued
    queued = nil
    runCheck(followUp)
  end
end

local function fail(message, opts)
  status.phase = "error"
  status.error = message
  finish(opts, true)
end

local function complete(raw, opts)
  lastDryRun = raw
  applyDryRun(raw)
  finish(opts, false)
end

local function onDryRun(result, opts, gen)
  local stderr = shared.cleanText(result.stderr)
  local problems = shared.errorLines(stderr)
  if result.timedOut then
    fail(tr("errors.timeout"), opts)
    return
  end

  local entries = shared.parseTransaction(shared.cleanText(result.stdout))
  if result.exitCode ~= 0 and #entries == 0 then
    fail(problems[#problems] or shared.lastLine(stderr) or tr("errors.exit_code", { code = result.exitCode }), opts)
    return
  end
  if #entries == 0 and #problems > 0 then
    fail(problems[#problems], opts)
    return
  end
  if result.exitCode ~= 0 and #problems == 0 then
    table.insert(problems, shared.lastLine(stderr) or tr("errors.exit_code", { code = result.exitCode }))
  end

  local raw = {
    entries = entries,
    installed = {},
    warnings = problems,
    checkedAt = os.time(),
  }

  local wanted, any = {}, false
  for _, entry in ipairs(entries) do
    if entry.action == shared.ACTION_UPDATE then
      wanted[entry.name] = true
      any = true
    end
  end
  if not any then
    complete(raw, opts)
    return
  end

  local accepted = noctalia.runAsync({ "xbps-query", "-l" }, function(query)
    if gen ~= generation then
      return
    end
    if query.exitCode == 0 and not query.timedOut then
      raw.installed = shared.parseInstalled(shared.cleanText(query.stdout), wanted)
    end
    complete(raw, opts)
  end, QUERY_TIMEOUT_MS)
  if not accepted then
    complete(raw, opts)
  end
end

local function findPkgdb()
  local names = noctalia.listDir(PKGDB_DIR)
  if names == nil then
    return nil
  end
  for _, name in ipairs(names) do
    if string.match(name, "^pkgdb%-[%d%.]+%.plist$") then
      return PKGDB_DIR .. "/" .. name
    end
  end
  return nil
end

local function pkgdbInfo()
  if pkgdbPath == nil then
    pkgdbPath = findPkgdb()
    if pkgdbPath == nil then
      return nil
    end
  end
  local info = noctalia.fileInfo(pkgdbPath)
  if info == nil then
    pkgdbPath = nil
  end
  return info
end

local function markPkgdbSeen()
  local info = pkgdbInfo()
  if info ~= nil then
    pkgdbMtime = info.mtime
    pkgdbChangedAt = nil
  end
end

local function watchPkgdb(now)
  local info = pkgdbInfo()
  if info == nil then
    return
  end
  if pkgdbMtime == nil then
    pkgdbMtime = info.mtime
  elseif info.mtime ~= pkgdbMtime then
    pkgdbMtime = info.mtime
    pkgdbChangedAt = now
  elseif pkgdbChangedAt ~= nil and now - pkgdbChangedAt >= PKGDB_SETTLE_S then
    pkgdbChangedAt = nil
    runCheck({})
  end
end

runCheck = function(opts)
  opts = opts or {}
  if checking then
    queued = {
      manual = (queued ~= nil and queued.manual) or opts.manual,
      afterUpdate = (queued ~= nil and queued.afterUpdate) or opts.afterUpdate,
    }
    return
  end

  if not noctalia.commandExists("xbps-install") then
    status.phase = "unsupported"
    status.error = tr("status.unsupported")
    publish()
    nextCheckAt = nil
    if opts.manual then
      noctalia.notifyError(tr("notify.title_error"), status.error)
    end
    return
  end

  checking = true
  generation += 1
  local gen = generation
  checkStartedAt = os.time()
  markPkgdbSeen()
  status.phase = "checking"
  publish()

  local argv = { "xbps-install", "-u", "-n" }
  if syncRepos then
    table.insert(argv, 2, "-M")
  end
  local accepted = noctalia.runAsync(argv, function(result)
    if gen == generation then
      onDryRun(result, opts, gen)
    end
  end, DRY_RUN_TIMEOUT_MS)
  if not accepted then
    fail(tr("errors.spawn"), opts)
  end
end

local function resolveElevation()
  local choice = noctalia.getConfig("elevation") or "auto"
  if choice ~= "auto" then
    return choice
  end
  for _, tool in ipairs({ "sudo", "doas", "pkexec" }) do
    if noctalia.commandExists(tool) then
      return tool
    end
  end
  return nil
end

local function startUpgrade()
  local command = noctalia.string.trim(noctalia.getConfig("update_command") or "")
  if command == "" then
    local elevate = resolveElevation()
    if elevate == nil then
      noctalia.notifyError(tr("notify.title_error"), tr("errors.no_elevation"))
      return
    end
    command = shared.upgradeCommand(elevate, status.xbpsFirst)
  end

  local script = shared.terminalScript(command, {
    title = tr("terminal.title"),
    done = tr("terminal.done"),
    failed = tr("terminal.failed"),
    close = tr("terminal.close"),
  })
  if not noctalia.runInTerminal(script) then
    noctalia.notifyError(tr("notify.title_error"), tr("errors.no_terminal"))
  end
end

noctalia.state.watch(shared.COMMAND_KEY, function(command)
  if type(command) ~= "table" then
    return
  end
  if command.action == "check" then
    runCheck({ manual = command.notify == true })
  elseif command.action == "upgrade" then
    startUpgrade()
  end
end)

function onIpc(event, payload)
  if event == "check" then
    if payload == "after-update" then
      runCheck({ afterUpdate = true })
    else
      runCheck({ manual = true })
    end
  elseif event == "update" then
    startUpgrade()
  else
    noctalia.log(`unknown IPC event '{event}' (expected check or update)`)
  end
end

function onConfigChanged()
  local interval = intervalSeconds()
  if interval ~= currentInterval then
    currentInterval = interval
    if lastFinishedAt ~= nil and not checking then
      scheduleFrom(lastFinishedAt, status.phase == "error")
    end
  end

  local sync = noctalia.getConfig("sync_repos") ~= false
  if sync ~= syncRepos then
    syncRepos = sync
    runCheck({})
  elseif lastDryRun ~= nil and not checking and status.phase ~= "error" then
    applyDryRun(lastDryRun)
    publish()
  end
end

function update()
  local now = os.time()
  if checking and now - checkStartedAt >= CHECK_STALL_S then
    generation += 1
    fail(tr("errors.stalled"), {})
  end
  watchPkgdb(now)
  if not checking and nextCheckAt ~= nil and now >= nextCheckAt then
    runCheck({})
  end
end

noctalia.setUpdateInterval(TICK_MS)
publish()
