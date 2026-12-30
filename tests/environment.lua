-- Optional component adapters: doubles represent installed mods, never physical vehicles.
local names = {'extensions', 'core_camera', 'core_environment', 'be', 'FS', 'getMissionFilename', 'getPlayerVehicle', 'getAllVehicles'}
local saved, loaded = {}, {}
for _, k in ipairs(names) do saved[k] = rawget(_G, k) end
local mods = {'cargoEarth/environment', 'cargoEarth/ambientTraffic', 'ghosttraffic/brain', 'ghosttraffic/roads', 'ghosttraffic/bake',
  'snowWeather/flakes', 'snowWeather/shelter', 'snowWeather/settings', 'snowWeather/state'}
for _, k in ipairs(mods) do loaded[k] = package.loaded[k] end
local calls, pos, exists, cache, nativeState = {}, {x = 0, y = 0, z = 2}, false, true, 'off'
local function hit(k) calls[k] = (calls[k] or 0) + 1 end
extensions = {
  ghostTraffic = {opts = {enabled = false}, stats = function() return {state = nativeState} end,
    set = function() error('must not change native settings') end, restart = function() error('must not spawn native pool') end},
  snowWeather_core = {setModEnabled = function() error('must not invoke full snow controller') end}
}
local native = extensions.ghostTraffic
core_camera = {getPosition = function() return pos end, getForward = function() return {x = 0, y = 1, z = 0} end,
  getFovDeg = function() return 65 end, getActiveCamName = function() return 'driver' end}
core_environment = {getLightState = function() return {isNight = false} end}
getMissionFilename = function() return 'test.mis' end
getPlayerVehicle = function() return nil end
getAllVehicles = function() return {{getId = function() return 9 end, getActive = function() return true end,
  getPosition = function() return {x = 100, y = 0, z = 0} end, getVelocity = function() return {x = 2, y = 0, z = 0} end}} end
be = {queueAllObjectLua = function() error('no vehicle commands') end}
FS = {findFiles = function() return {'/vehicles/simple_traffic/car.pc'} end}
local snowSettings = {values = {modEnabled = false}}
local snowState = {currentIntensity = 0}
local flakes = {
  exist = function() return exists end,
  create = function() hit('snowCreate') exists = true return true end,
  delete = function() hit('snowDelete') exists = false end,
  forget = function() exists = false end,
  update = function(value) calls.intensity = value hit('snowUpdate') end,
  advance = function() hit('snowAdvance') end, waitForTextures = function() end,
  followSeat = function(driver) assert(driver == true) hit('seat') end
}
local brain = {cfgs = {}, ghosts = {}}
function brain.addConfig(c) c.pool, c.objs = {}, 0 brain.cfgs[#brain.cfgs + 1] = c return c end
function brain.makeObject(c) c.objs = c.objs + 1 c.pool[#c.pool + 1] = {} hit('make') end
function brain.destroyObjects(gone)
  hit('destroy')
  brain.ghosts = {}
  for _, c in ipairs(brain.cfgs) do c.pool, c.objs = {}, 0 end
end
function brain.shift(x, y, z) assert(x == 0 and y == 0 and z == 0) hit('shift') end
function brain.update(dt, focus, cam, opts, reals)
  assert(dt > 0 and opts.physicsCars == 0)
  assert(reals[1].id == 9, 'all real vehicles are read for avoidance')
  hit('trafficUpdate')
end
function brain.populate(focus, cam, target, min, radius, budget, initial, reals)
  assert(budget <= 3 and not initial and radius <= 900)
  calls.zones = calls.zones or {}
  calls.zones[focus.x .. ':' .. focus.y] = true
  for i = 1, math.min(budget, target - #brain.ghosts) do
    brain.ghosts[#brain.ghosts + 1] = {x = focus.x, y = focus.y, e = {a = 'a', b = 'b'}}
  end
  hit('populate')
end
brain.cull = function() end
brain.removeGhost = function(i) table.remove(brain.ghosts, i) end
brain.cullInside = function() hit('inside') end
brain.cullNearReals = function(reals, radius) assert(radius >= 30) hit('avoid') end
brain.setNight = function() end
brain.convertStep = function() end
local roads = {edges = {{}}, nodes = {a = {}, b = {}}}
roads.build = function() hit('roads') return true end
package.loaded['ghosttraffic/brain'] = brain
package.loaded['ghosttraffic/roads'] = roads
package.loaded['ghosttraffic/bake'] = {
  cached = function() hit('cacheRead') return cache and {shape = 'cached.dae'} or nil end,
  paintMaterial = function() hit('paint') return true end
}
package.loaded['snowWeather/flakes'] = flakes
package.loaded['snowWeather/settings'] = snowSettings
package.loaded['snowWeather/state'] = snowState
package.loaded['snowWeather/shelter'] = {update = function(dt) hit('shelter') calls.shelterDt = dt end,
  amount = function() return .75 end, reset = function() hit('shelterReset') end}
package.loaded['cargoEarth/environment'], package.loaded['cargoEarth/ambientTraffic'] = nil, nil
local E = require('cargoEarth/environment')
E.tick(.1, .1)
assert(next(calls) == nil, 'disabled effects do not touch installed mods')
assert(E.state().snow == 'off' and not E.state().traffic)
assert(E.action('bad', 'heavy') == false)
assert(E.action('snow', 'bad') == false)
assert(E.action('traffic', 'true') == false)
assert(E.action('snow', 'light'))
E.tick(.1, .1)
assert(exists and calls.snowCreate == 1 and calls.intensity > 0 and calls.seat == 1)
assert(snowState.appliedShelter == .75, 'shelter result reaches the snowfall component')
assert(snowSettings.values.modEnabled == false, 'native settings remain unchanged')
E.tick(.1, 0)
assert(calls.snowCreate == 1)
assert(E.action('snow', 'off') and not exists)
snowSettings.values.modEnabled = true
assert(not E.action('snow', 'heavy'), 'refuse ownership of running native snow')
assert(E.state().snowError:find('native'))
snowSettings.values.modEnabled = false
assert(E.action('snow', 'heavy'))
E.tick(.1, .1)
snowSettings.values.modEnabled = true
local deleted = calls.snowDelete
E.tick(.1, .1)
assert(E.state().snow == 'off' and calls.snowDelete == deleted, 'reactivation hands visuals back, does not delete native objects')
snowSettings.values.modEnabled = false

native.opts.enabled = true
assert(not E.action('traffic', true), 'native physical setup is never started/stopped by Cargo')
native.opts.enabled = false
cache = false
assert(not E.action('traffic', true))
assert(E.state().trafficError:find('solo'), 'missing cache gives actionable solo preparation message')
cache = true
assert(E.action('traffic', true))
for i = 1, 20 do
  local made, n = calls.make or 0, #brain.ghosts
  E.tick(.1, .1)
  assert((calls.make or 0) - made <= 3 and #brain.ghosts - n <= 3)
end
assert(E.state().traffic and E.state().ghosts <= 150)
local zones = 0
for _ in pairs(calls.zones) do zones = zones + 1 end
assert(zones == 5, 'traffic population rotates across five loaded-road zones')
assert(calls.avoid > 0 and calls.inside > 0)
local outsideVisible, outsideHidden = {x = 1000, y = 0, visible = true}, {x = -901, y = 0, visible = false}
brain.ghosts[#brain.ghosts + 1], brain.ghosts[#brain.ghosts + 2] = outsideVisible, outsideHidden
E.tick(.1, .1)
for _, g in ipairs(brain.ghosts) do
  assert(g ~= outsideVisible and g ~= outsideHidden, '900 m cap applies even when native culling retains visible or hidden ghosts')
end
local updates = calls.trafficUpdate
E.tick(.1, 0)
assert(calls.trafficUpdate == updates, 'paused simulation does not move traffic')
local builds = calls.roads
E.roadsChanged()
E.roadsChanged()
E.tick(1.1, .1)
assert(calls.roads == builds + 1 and not calls.shift, 'coalesced graph rebuild must not rebind stale numeric indexes')
local oldDestroy = calls.destroy
brain.ghosts[1] = {x = 0, y = 0, e = {a = 1, b = 2}, prev = {a = 3, b = 4}, plan = {{a = 5, b = 6}}}
roads.nodes = {{x = 900}, {x = 1000}} -- reused indexes now refer to unrelated roads
brain.shift = function() error('old previous/planned endpoints no longer exist') end
E.roadsChanged()
E.tick(1.1, 1.1)
assert(E.state().traffic and calls.destroy == oldDestroy + 1, 'numeric reindex and unloaded plans reset visuals, not disable traffic')
local previousShift = brain.shift
brain.shift = function()
  for _, g in ipairs(brain.ghosts) do assert(roads.nodes[g.e.a], 'native rebind requires existing endpoints') end
  previousShift(0, 0, 0)
end
roads.nodes = {}
E.roadsChanged()
E.tick(1.1, 1.1)
assert(E.state().traffic, 'unloaded road endpoints repopulate safely, not disable traffic')
roads.nodes = {a = {}, b = {}}
E.resetWorld()
assert(#brain.ghosts == 0)
E.tick(1.1, .1)
assert(E.state().traffic, 'rebase keeps requested cosmetic mode with a fresh graph')
native.opts.enabled = true -- checkbox only; native Load has not been pressed
local checkboxDestroy = calls.destroy
E.tick(.1, .1)
assert(not E.state().traffic and #brain.ghosts == 0 and #brain.cfgs == 0 and calls.destroy == checkboxDestroy + 1,
  'checkbox-only enable cleans Cargo visuals while native runtime remains off')
assert(E.action('traffic', false) and #brain.ghosts == 0)
native.opts.enabled = false
assert(E.action('traffic', true))
E.tick(.1, .1)
nativeState = 'run'
native.opts.enabled = true
local destroyed = calls.destroy
E.tick(.1, .1)
assert(not E.state().traffic and calls.destroy == destroyed, 'native activation relinquishes shared brain ownership')
native.opts.enabled = false
nativeState = 'off'
assert(not E.action('traffic', true), 'do not steal native-owned leftover objects')
brain.destroyObjects() -- native restart/teardown clears its own objects
brain.cfgs = {}
assert(E.action('traffic', true))
brain.update = function() error('broken adapter') end
E.tick(.1, .1)
assert(not E.state().traffic and E.state().trafficError:find('broken adapter'))
assert(E.action('snow', 'light'))
flakes.update = function() error('snow failed') end
E.tick(.1, .1)
assert(E.state().snow == 'off' and E.state().snowError:find('snow failed') and not exists)
local deleteSnow, destroyTraffic = flakes.delete, brain.destroyObjects
assert(E.action('snow', 'light'))
flakes.delete = function() error('snow cleanup failed') end
assert(not E.action('snow', 'off'))
assert(E.state().snow == 'off', 'cleanup failure must detach the snow controller')
flakes.delete = deleteSnow
assert(E.action('traffic', true))
brain.destroyObjects = function() error('traffic cleanup failed') end
assert(not E.action('traffic', false))
assert(not E.state().traffic, 'cleanup failure must detach the traffic controller')
brain.destroyObjects = destroyTraffic
brain.destroyObjects()
brain.cfgs = {}
E.stop(true)
assert(not E.state().traffic and E.state().snow == 'off')
extensions.snowWeather_core = nil
assert(not E.action('snow', 'light') and E.state().snowError:find('Snow Anywhere'))
extensions.ghostTraffic = nil
assert(not E.action('traffic', true) and E.state().trafficError:find('Ghost Traffic'))
for _, k in ipairs(mods) do package.loaded[k] = loaded[k] end
for _, k in ipairs(names) do rawset(_G, k, saved[k]) end
local core, env = require('cargoEarth/core'), require('cargoEarth/environment')
local oldState, oldAction, oldRoads = env.state, env.action, env.roadsChanged
local marker, requested, changed = {}, nil, 0
env.state = function() return marker end
env.action = function(name, value) requested = {name, value} end
env.roadsChanged = function() changed = changed + 1 end
assert(core.environmentState() == marker)
assert(core.environmentDo('snow', 'heavy') == marker)
assert(requested[1] == 'snow' and requested[2] == 'heavy')
core.onNavgraphReloaded()
assert(changed == 1, 'streamed Earth navgraph reload reaches the local adapter')
env.state, env.action, env.roadsChanged = oldState, oldAction, oldRoads
print('Environment: cosmetic ownership, cache-only traffic, five zones, budgets, road refresh, rebase and fail-closed cleanup verified')
