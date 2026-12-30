-- Optional Ghost Traffic 1.7 component adapter. Never runs its physical-car controller.
local M = {}
local brain, roads, native, owned, dirty, ready, lastFocus
local poolMade, zone, refresh = 0, 0, 0
local renderRows, renderTargets
local TARGET, RADIUS = 150, 900
local offsets = {{0, 0}, {-.45, -.45}, {-.45, .45}, {.45, -.45}, {.45, .45}}

local function controller()
  return extensions and extensions.ghostTraffic
end
local function nativeIdle(n)
  return n and type(n.stats) == 'function' and n.stats().state == 'off'
end
local function nativeOff(n)
  return n and n.opts and n.opts.enabled == false and nativeIdle(n)
end
local function need(mod, methods)
  for _, name in ipairs(methods) do assert(type(mod[name]) == 'function', 'Incompatible Ghost Traffic: ' .. name) end
end

function M.active() return owned == true end
function M.count() return owned and brain and #brain.ghosts or 0 end
function M.stop(levelGone)
  local oldBrain, oldNative, wasOwned = brain, native, owned
  owned, brain, roads, native, lastFocus = false, nil, nil, nil, nil
  renderRows, renderTargets = nil, nil
  if wasOwned and controller() == oldNative and nativeIdle(oldNative) then
    oldBrain.destroyObjects(levelGone)
    oldBrain.cfgs = {}
  end
end

function M.start()
  if owned then return true end
  native = controller()
  assert(native, 'Install Ghost Traffic 1.7 separately.')
  assert(nativeOff(native), 'Turn the native Ghost Traffic controller off in solo before using Cargo traffic.')
  brain, roads = require('ghosttraffic/brain'), require('ghosttraffic/roads')
  local bake = require('ghosttraffic/bake')
  need(brain, {'addConfig', 'makeObject', 'destroyObjects', 'removeGhost', 'update', 'populate', 'cull',
    'cullInside', 'cullNearReals', 'setNight', 'convertStep'})
  need(roads, {'build'})
  need(bake, {'cached', 'paintMaterial'})
  assert(#brain.ghosts == 0 and #brain.cfgs == 0, 'Native Ghost Traffic still owns objects; switch it off first.')
  owned, dirty, ready, poolMade, zone, refresh = true, true, false, 0, 0, 0
  local files = FS:findFiles('/vehicles/simple_traffic/', '*.pc', -1, false, false) or {}
  table.sort(files)
  for _, path in ipairs(files) do
    local info = bake.cached(path:gsub('^/', ''))
    if info then
      brain.addConfig({key = path:match('([^/]+)%.pc$'), model = 'simple_traffic', config = path, info = info})
      if #brain.cfgs >= 10 then break end
    end
  end
  assert(#brain.cfgs > 0, 'No cached shapes. Prepare Ghost Traffic in solo, then switch its native controller off.')
  assert(bake.paintMaterial(), 'Ghost Traffic paint material is unavailable.')
  brain.extraOnly = false
  return true
end

function M.roadsChanged() dirty = true end
function M.resetWorld()
  if not owned then return end
  if controller() ~= native or not nativeOff(native) then M.stop() return end
  brain.destroyObjects()
  dirty, ready, poolMade, refresh, lastFocus = true, false, 0, 0, nil
  renderRows, renderTargets = nil, nil
end

local function view()
  local p, f = core_camera.getPosition(), core_camera.getForward()
  local len = math.sqrt(f.x * f.x + f.y * f.y)
  local cam = {pos = p, fwd = {x = len > .001 and f.x / len or 0, y = len > .001 and f.y / len or 1},
    cosHalf = .25}
  local focus = {x = p.x, y = p.y, vx = 0, vy = 0, fx = cam.fwd.x, fy = cam.fwd.y}
  local player = getPlayerVehicle and getPlayerVehicle(0)
  if player then
    local at, vel = player:getPosition(), player:getVelocity()
    focus.x, focus.y, focus.vx, focus.vy = at.x, at.y, vel.x, vel.y
    focus.walker = player:getJBeamFilename() == 'unicycle'
  end
  return focus, cam
end

local function realVehicles()
  local result = {}
  for _, vehicle in pairs(getAllVehicles() or {}) do
    if vehicle:getActive() then
      local p, v = vehicle:getPosition(), vehicle:getVelocity()
      result[#result + 1] = {id = vehicle:getId(), x = p.x, y = p.y, vx = v.x, vy = v.y}
    end
  end
  return result
end

local function checkOwner()
  if controller() ~= native or not nativeOff(native) then
    M.stop()
    error('Native Ghost Traffic reactivated; Cargo relinquished control.')
  end
end
local function geo(api, p)
  local lat, lon, h = api.toGeo(p.x, p.y, p.z)
  assert(lat and lon and h, 'Earth transform unavailable.')
  return {lat, lon, h}
end
function M.capture(api)
  checkOwner()
  local cars = {}
  for _, g in ipairs(brain.ghosts) do
    -- Native off-screen optimization skips transforms; publish the current pose without stepping time.
    brain.place(g, 0, false, 0, 0, false, false)
    local t = g.obj:getTransform()
    local p, x, y = t:getColumn(3), t:getColumn(0), t:getColumn(1)
    cars[#cars + 1] = {id = g.uid, model = g.c.key, p = geo(api, p),
      a = geo(api, {x = p.x + 10*x.x, y = p.y + 10*x.y, z = p.z + 10*x.z}),
      b = geo(api, {x = p.x + 10*y.x, y = p.y + 10*y.y, z = p.z + 10*y.z}),
      colors = {tostring(g.obj.instanceColor), tostring(g.obj.instanceColor1), tostring(g.obj.instanceColor2)}}
  end
  return cars
end
local function localPoint(api, p)
  assert(type(p) == 'table' and #p == 3, 'Invalid shared traffic coordinate.')
  for i, limit in ipairs({90, 180, 100000}) do
    assert(type(p[i]) == 'number' and p[i] == p[i] and math.abs(p[i]) <= limit, 'Invalid shared traffic coordinate.')
  end
  local x, y, z = api.toGame(p[1], p[2], p[3])
  assert(x and y and z, 'Earth transform unavailable.')
  return {x = x, y = y, z = z}
end
local function unit(x, y, z)
  local len = math.sqrt(x*x + y*y + z*z)
  if not (len > .00001 and len < math.huge) then return nil end
  return vec3(x/len, y/len, z/len)
end
function M.render(rows, api, dt)
  if not owned then return end
  checkOwner()
  assert(type(rows) == 'table' and #rows <= TARGET, 'Invalid shared traffic frame.')
  if rows ~= renderRows then
    local configs, targets = {}, {}
    for _, c in ipairs(brain.cfgs) do configs[c.key] = c end
    for _, r in ipairs(rows) do
      local c = configs[r.model]
      assert(c, 'Missing matching Ghost Traffic cache: ' .. tostring(r.model))
      assert(type(r.id) == 'number' and r.id >= 1 and r.id <= 1e9 and r.id % 1 == 0 and not targets[r.id],
        'Invalid shared traffic ID.')
      local p, a, b = localPoint(api, r.p), localPoint(api, r.a), localPoint(api, r.b)
      local x = unit(a.x-p.x, a.y-p.y, a.z-p.z)
      local y = unit(b.x-p.x, b.y-p.y, b.z-p.z)
      if not x or not y then return false end
      local z = unit(x.y*y.z-x.z*y.y, x.z*y.x-x.x*y.z, x.x*y.y-x.y*y.x)
      if not z then return false end
      assert(type(r.colors) == 'table', 'Invalid shared traffic paint.')
      for i = 1, 3 do
        assert(type(r.colors[i]) == 'string' and #r.colors[i] <= 96 and r.colors[i]:match('^[%d%.eE%+%- ]+$'),
          'Invalid shared traffic paint.')
      end
      targets[r.id] = {c = c, p = p, x = x, y = y, z = z, colors = r.colors}
    end
    renderRows, renderTargets = rows, targets
  end
  local focus, have = view(), {}
  for i = #brain.ghosts, 1, -1 do
    local g, t = brain.ghosts[i], renderTargets[brain.ghosts[i].uid]
    if not t or t.c ~= g.c or (t.p.x-focus.x)^2 + (t.p.y-focus.y)^2 > RADIUS^2 then
      brain.removeGhost(i)
    else have[g.uid] = g end
  end
  local added = 0
  for _, r in ipairs(rows) do
    local t, g = renderTargets[r.id], have[r.id]
    if (t.p.x-focus.x)^2 + (t.p.y-focus.y)^2 <= RADIUS^2 then
      if not g and added < 3 then
        if #t.c.pool == 0 and poolMade >= TARGET then
          for _, c in ipairs(brain.cfgs) do
            if #c.pool > 0 then table.remove(c.pool):delete(); c.objs = c.objs - 1; poolMade = poolMade - 1; break end
          end
        end
        if #t.c.pool == 0 and poolMade < TARGET then brain.makeObject(t.c); poolMade = poolMade + 1 end
        local o = table.remove(t.c.pool)
        if o then
          g = {uid = r.id, obj = o, c = t.c, x = t.p.x, y = t.p.y, z = t.p.z}
          brain.ghosts[#brain.ghosts + 1] = g
          added = added + 1
        end
      end
      if g then
        local alpha = math.min(1, math.max(0, dt or 0) / .4)
        g.x, g.y, g.z = g.x + (t.p.x-g.x)*alpha, g.y + (t.p.y-g.y)*alpha, g.z + (t.p.z-g.z)*alpha
        local m = MatrixF(true)
        m:setColumn(0, t.x); m:setColumn(1, t.y); m:setColumn(2, t.z); m:setColumn(3, vec3(g.x, g.y, g.z))
        g.obj:setTransform(m)
        g.obj.instanceColor, g.obj.instanceColor1, g.obj.instanceColor2 = t.colors[1], t.colors[2], t.colors[3]
        g.obj:setHidden(false)
      end
    end
  end
end

function M.tick(dt)
  if not owned then return end
  checkOwner()
  if dt <= 0 then return end
  local focus, cam = view()
  if lastFocus and (lastFocus.x - focus.x)^2 + (lastFocus.y - focus.y)^2 > RADIUS^2 then M.resetWorld() end
  lastFocus = {x = focus.x, y = focus.y}
  refresh = math.max(0, refresh - dt)
  if dirty and refresh == 0 then
    local wasReady = ready
    ready = roads.build() == true
    dirty, refresh = not ready, 1
    if wasReady then
      -- Rebuilt graphs reuse numeric indexes; old current/previous/planned edges are unsafe.
      brain.destroyObjects()
      poolMade = 0
    end
  end
  if not ready then return end
  -- Pool growth and population both stay bounded, even on the first frame.
  for _ = 1, math.min(3, TARGET - poolMade) do
    local c = brain.cfgs[poolMade % #brain.cfgs + 1]
    brain.makeObject(c)
    poolMade = poolMade + 1
  end
  local reals = realVehicles()
  local signals = extensions and extensions.core_trafficSignals
  brain.signals = signals and signals.getMapNodeSignals and signals.getMapNodeSignals() or nil
  brain.update(math.min(dt, .1), focus, cam, {physicsCars = 0, rayDist = 220, overtake = .15, aggression = .3}, reals)
  brain.cull(focus, cam, RADIUS)
  -- Native culling has visibility hysteresis beyond the advertised local radius.
  for i = #brain.ghosts, 1, -1 do
    local g = brain.ghosts[i]
    if (g.x - focus.x)^2 + (g.y - focus.y)^2 > RADIUS^2 then brain.removeGhost(i) end
  end
  brain.cullInside(focus, cam, 60)
  brain.cullNearReals(reals, 35)
  zone = zone % #offsets + 1
  local center = {x = focus.x + offsets[zone][1] * RADIUS, y = focus.y + offsets[zone][2] * RADIUS,
    vx = focus.vx, vy = focus.vy, fx = focus.fx, fy = focus.fy}
  local count = 0
  for _, g in ipairs(brain.ghosts) do
    local closest, distance = 1, math.huge
    for i, offset in ipairs(offsets) do
      local d = ((g.x or 0) - focus.x - offset[1]*RADIUS)^2 + ((g.y or 0) - focus.y - offset[2]*RADIUS)^2
      if d < distance then closest, distance = i, d end
    end
    if closest == zone then count = count + 1 end
  end
  local add = math.min(3, TARGET - #brain.ghosts, math.max(0, TARGET / #offsets - count))
  if add > 0 then brain.populate(center, cam, #brain.ghosts + add, 30, RADIUS / 3, add, false, reals) end
  local light = core_environment and core_environment.getLightState and core_environment.getLightState()
  brain.setNight(light and light.isNight == true or false)
  brain.convertStep(.001)
end
return M
