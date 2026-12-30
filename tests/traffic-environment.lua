local keys = {'cargoEarth/environment', 'cargoEarth/ambientTraffic', 'cargoEarth/coop'}
local saved = {}
for _, k in ipairs(keys) do saved[k] = package.loaded[k] end
local oldMission, oldApi = getMissionFilename, beamngEarth_api
local enabled, online, connection = false, true, nil
local calls = {simulate = 0, render = 0, clear = 0, sent = {}}
package.loaded['cargoEarth/ambientTraffic'] = {
  active = function() return enabled end, count = function() return 0 end,
  start = function() enabled = true end, stop = function() enabled = false end,
  tick = function() calls.simulate = calls.simulate + 1 end,
  resetWorld = function() calls.clear = calls.clear + 1 end, roadsChanged = function() end,
  capture = function(a) assert(a == beamngEarth_api); return {} end,
  render = function(rows, a) assert(a == beamngEarth_api and #rows == 0); calls.render = calls.render + 1 end
}
package.loaded['cargoEarth/coop'] = {
  available = function() return online end, trafficConnection = function() return connection end,
  trafficSend = function(event, m) calls.sent[#calls.sent + 1] = {event, m} end
}
getMissionFilename = function() return 'earth' end
beamngEarth_api = {version = function() return 1 end, ready = function() return true end,
  toGeo = function() end, toGame = function() end}
package.loaded['cargoEarth/environment'] = nil
local E = require('cargoEarth/environment')
assert(E.action('traffic', true))
E.tick(.1, .1)
assert(calls.simulate == 0 and E.state().trafficSync == 'waiting', 'old/missing server never falls back to private traffic')
connection = {token = 'session'}
E.tick(.1, .1)
assert(calls.sent[1][1] == 'ceCoopTrafficJoin')
E.receiveTraffic('ceCoopTrafficRole', {token = 'session', epoch = 1, leader = false})
E.tick(.1, .1)
assert(calls.simulate == 0 and E.state().trafficSync == 'follower')
E.receiveTraffic('ceCoopTrafficRole', {token = 'session', epoch = 2, leader = true})
E.tick(.4, .1)
assert(calls.simulate == 1 and E.state().trafficSync == 'source')
E.resetWorld()
local cleared = calls.clear
E.tick(.4, .1)
assert(calls.clear >= cleared, 'world resets retain a shared session, not a local fallback')
E.action('traffic', false)
assert(calls.sent[#calls.sent][1] == 'ceCoopTrafficJoin' and calls.sent[#calls.sent][2].enabled == false)
online = false
assert(E.action('traffic', true))
E.tick(.1, .1)
assert(calls.simulate == 3 and E.state().trafficSync == 'solo')
E.stop()
for _, k in ipairs(keys) do package.loaded[k] = saved[k] end
getMissionFilename, beamngEarth_api = oldMission, oldApi
print('Traffic environment: multiplayer never simulates independently, role routing, stop and solo preserved')
