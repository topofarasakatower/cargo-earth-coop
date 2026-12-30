-- Session-local cosmetic effects; installed mods and their full controllers stay separate.
local traffic = require('cargoEarth/ambientTraffic')
local coop = require('cargoEarth/coop')
local Sync = require('cargoEarth/trafficSync')
local M = {}
local snow, snowError, trafficError = 'off'
local flakes, shelter, settings, state, native, lastCamera, snowTick
local session
local function earthApi()
  local a = rawget(_G, 'beamngEarth_api')
  if a and a.version and a.version() == 1 and a.ready and a.ready()
    and type(a.toGeo) == 'function' and type(a.toGame) == 'function' then return a end
end
local function stopSession()
  local old = session
  session = nil
  if old then old:stop() end
end
local function startSession()
  session = Sync.new({
    send = coop.trafficSend, clear = traffic.resetWorld,
    simulate = function(dt) if earthApi() then traffic.tick(dt) end end,
    capture = function() local a = earthApi(); return a and traffic.capture(a) or {} end,
    render = function(rows, dt) local a = earthApi(); traffic.render(a and rows or {}, a, dt) end
  })
end

local function snowController() return extensions and extensions.snowWeather_core end
local function relinquished() return native ~= snowController() or settings.values.modEnabled ~= false end
local function stopSnow(gone)
  local oldFlakes, oldShelter = flakes, shelter
  local ours = flakes and not relinquished()
  snow, flakes, shelter, settings, state, native, lastCamera = 'off', nil, nil, nil, nil, nil, nil
  if ours then
    if gone then oldFlakes.forget() else oldFlakes.delete() end
    oldShelter.reset()
  end
end
local function startSnow(mode)
  native = snowController()
  assert(native, 'Install Snow Anywhere separately.')
  settings = require('snowWeather/settings')
  assert(settings.values.modEnabled == false, 'Turn the native Snow Anywhere controller off in solo first.')
  flakes, shelter, state = require('snowWeather/flakes'), require('snowWeather/shelter'), require('snowWeather/state')
  for _, name in ipairs({'exist', 'create', 'delete', 'forget', 'update', 'advance', 'waitForTextures', 'followSeat'}) do
    assert(type(flakes[name]) == 'function', 'Incompatible Snow Anywhere: ' .. name)
  end
  assert(type(shelter.update) == 'function' and type(shelter.reset) == 'function' and type(shelter.amount) == 'function',
    'Incompatible Snow Anywhere shelter.')
  snow, snowTick = mode, 0
end

function M.state()
  return {snow = snow, traffic = traffic.active(), ghosts = traffic.count(), radius = 900, limit = 150,
    snowAvailable = snowController() ~= nil, trafficAvailable = extensions and extensions.ghostTraffic ~= nil or false,
    snowError = snowError, trafficError = trafficError,
    trafficSync = traffic.active() and (session and session:status() or 'solo') or 'off'}
end
function M.action(name, value)
  if name == 'snow' and (value == 'off' or value == 'light' or value == 'heavy') then
    local ok, err = pcall(function()
      stopSnow()
      if value ~= 'off' then startSnow(value) end
    end)
    snowError = not ok and tostring(err) or nil
    if not ok then pcall(stopSnow) end
    return ok
  elseif name == 'traffic' and type(value) == 'boolean' then
    local ok, err = pcall(function()
      stopSession()
      if value then
        traffic.start()
        if coop.available() then startSession() end
      else traffic.stop() end
    end)
    trafficError = not ok and tostring(err) or nil
    if not ok then pcall(stopSession); pcall(traffic.stop) end
    return ok
  end
  return false
end

local function snowFrame(dtReal, dtSim)
  assert(not relinquished(), 'Native Snow Anywhere reactivated; Cargo relinquished control.')
  local camera = core_camera.getPosition()
  local elapsed = math.max(.001, dtReal)
  if lastCamera then
    state.cameraVelocity = {x = (camera.x - lastCamera.x) / elapsed, y = (camera.y - lastCamera.y) / elapsed,
      z = (camera.z - lastCamera.z) / elapsed}
    local v = state.cameraVelocity
    state.cameraSpeed = math.sqrt(v.x*v.x + v.y*v.y + v.z*v.z)
  end
  lastCamera = {x = camera.x, y = camera.y, z = camera.z}
  state.currentIntensity = snow == 'light' and .25 or .8
  local name = core_camera.getActiveCamName and core_camera.getActiveCamName() or ''
  local driver = name:match('^driver') ~= nil or name:match('^occupant') ~= nil
  if state.inDriverCam ~= driver then state.inDriverCam = driver flakes.followSeat(driver) end
  if not flakes.exist() then assert(flakes.create(), 'Snow precipitation could not be created.') end
  flakes.waitForTextures(dtReal)
  flakes.advance(dtSim, dtReal)
  snowTick = snowTick + dtReal
  if snowTick >= .1 then
    shelter.update(snowTick)
    snowTick = 0
    state.appliedShelter = shelter.amount()
    flakes.update(state.currentIntensity)
  end
end

function M.tick(dtReal, dtSim)
  if not getMissionFilename or getMissionFilename() == '' then return end
  dtReal, dtSim = math.max(0, dtReal or 0), math.max(0, dtSim or 0)
  if snow ~= 'off' then
    local ok, err = pcall(snowFrame, dtReal, dtSim)
    if not ok then snowError = tostring(err) pcall(stopSnow) end
  end
  if traffic.active() then
    local ok, err = pcall(function()
      if not session and coop.available() then startSession() end
      if session then session:tick(dtReal, dtSim, coop.trafficConnection()) else traffic.tick(dtSim) end
    end)
    if not ok then trafficError = tostring(err) pcall(stopSession); pcall(traffic.stop) end
  end
end
function M.receiveTraffic(event, m)
  if session then session:receive(event, m) end
end
function M.roadsChanged() traffic.roadsChanged() end
function M.resetWorld()
  local ok, err = pcall(traffic.resetWorld)
  if not ok then trafficError = tostring(err) pcall(traffic.stop) end
  lastCamera = nil
end
function M.stop(gone)
  pcall(stopSession)
  local ok, err = pcall(stopSnow, gone)
  if not ok then snowError = tostring(err) end
  ok, err = pcall(traffic.stop, gone)
  if not ok then trafficError = tostring(err) end
end
return M
