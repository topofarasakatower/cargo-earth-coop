local P = require('cargoEarth/coop_protocol')
local function courierJob()
  return { id = 'r1>addr1', kind = 'food', from = { id = 'r1', n = 'Bistro', g = { 50.08, 14.42 } },
    to = { id = 'addr1', n = 'Home', g = { 50.09, 14.43 } }, cargo = 'food', cargoName = 'Pizza', km = 2.4, pay = 180,
    fn = function() end, nested = { ok = true, cycle = nil } }
end
local j = courierJob(); j.nested.cycle = j
local d, err = P.descriptor('courier', j)
assert(d and err == nil and d.kind == 'courier' and d.convoyable == true)
assert(d.summary.title == 'Pizza' and d.summary.from.lat == 50.08 and d.summary.to.name == 'Home' and d.summary.pay == 180)
assert(d.summary.requirements == 'Any car' and d.job.fn == nil and d.job.nested.cycle == nil and d.job.nested.ok == true)
local truck = { id = 'd1>d2:gravel:1', from = { n = 'Quarry', g = { 50.1, 14.1 } }, to = { n = 'Site', g = { 50.2, 14.2 } },
  cargoName = 'Gravel', trailer = 'tipper', km = 40, pay = 4200, haul = { gg = true }, paymentId = 'x', startedAt = 5 }
local td = P.descriptor('trucking', truck)
assert(td.kind == 'trucking' and td.convoyable == true and td.summary.requirements:find('Truck'))
assert(td.job.paymentId == nil and td.job.startedAt == nil and td.job.haul.gg == true)
assert(P.descriptor('taxi', truck) == nil and select(2, P.descriptor('taxi', truck)) == 'bad_job')
assert(P.descriptor('courier', { from = {} }) == nil)
-- jobs tied to the publisher's own trailer or company shift cannot be handed to another player
local ownTrailer = { id = 't1', from = { n = 'A', g = { 50, 14 } }, to = { n = 'B', g = { 50.1, 14.1 } },
  cargoName = 'Sofa', km = 10, pay = 500, haul = { tier = 'trailer', pool = 'rig-9', family = 'utility' } }
assert(P.descriptor('trucking', ownTrailer) == nil and select(2, P.descriptor('trucking', ownTrailer)) == 'unsupported')
local shift = { id = 's1', from = { n = 'A', g = { 50, 14 } }, to = { n = 'B', g = { 50.1, 14.1 } },
  cargoName = 'Parcel', km = 5, pay = 90, companyShift = 'c7' }
assert(P.descriptor('courier', shift) == nil and select(2, P.descriptor('courier', shift)) == 'unsupported')
-- descriptor sanitization does not mutate original
assert(type(j.fn) == 'function')
-- claimJob
local cj = P.claimJob('7', truck)
assert(cj.id == 'd1>d2:gravel:1:coop:7' and cj.coop.boardId == '7' and cj.pay == 4200 and cj.paymentId == nil)
assert(cj ~= truck and cj.haul ~= truck.haul) -- deep copy
local noId = { from = { n = 'A', g = { 1, 2 } }, to = { n = 'B', g = { 3, 4 } }, pay = 1 }
assert(P.claimJob(12, noId).id == 'coop:coop:12' and P.claimJob(12, noId).coop.boardId == '12')
-- sanitize drops cycles and non-json values
local a = { 1, 2, fn = function() end }; a.self = a
local s = P.sanitize(a)
assert(s[1] == 1 and s[2] == 2 and s.fn == nil and s.self == nil)
print('coop-client task6 ok')

-- Task 7: client session handshake, board, publish, claim, close
local sent = {}
local handlers = {}
local jsonNext, jsonMap = 0, {}
_G.jsonEncode = function(t)
  jsonNext = jsonNext + 1
  local key = 'json:' .. jsonNext
  jsonMap[key] = t
  return key
end
_G.jsonDecode = function(s)
  if type(s) == 'string' and jsonMap[s] then return jsonMap[s] end
  return s
end
_G.TriggerServerEvent = function(name, data)
  sent[#sent + 1] = { name = name, data = _G.jsonDecode(data) }
end
_G.AddEventHandler = function(name, fn, tag) handlers[name] = fn end
_G.RemoveEventHandler = function() end
package.loaded['cargoEarth/coop'] = nil   -- earlier suite tests may have loaded core and its coop instance
local coop = require('cargoEarth/coop')
local generated, taken, takeOk = 0, {}, true
local fakeCore = { generate = function() generated = generated + 1 end,
  takeJob = function(j) taken[#taken + 1] = j; return takeOk end }
local fakeS = { mode = 'courier', job = nil, orders = { { job = {} } },
  offers = { { id = 'a', cargoName = 'Pie', from = { n = 'R', g = { 50, 14 } }, to = { n = 'C', g = { 50.1, 14.1 } }, km = 1, pay = 90 } } }
coop.setup(fakeCore, fakeS, { inOwnCar = function() return true end })
assert(coop.active() == false and coop.phoneState() == nil)
coop.tick(1)
assert(coop.phoneState() ~= nil and coop.phoneState().status == 'unavailable')
assert(#sent == 0)
coop.onWorldReady()
coop.tick(1)
assert(#sent == 1 and sent[1].name == 'ceCoopHello' and sent[1].data.proto == 1 and sent[1].data.addon == '0.15.0-coop.2')
coop.tick(2)
assert(#sent == 1)
-- welcome
handlers['ceCoopWelcome']({ proto = 1, serverId = 's1', playerKey = 'kA', rev = 3, board = {}, online = { { key = 'kA', name = 'Alice' } }, config = {} })
assert(coop.active() == true and coop.phoneState().status == 'active')
-- publish
coop.phoneTick()
assert(generated == 1 and sent[#sent].name == 'ceCoopBoardPublish' and sent[#sent].data.offers[1].kind == 'courier')
assert(sent[#sent].data.offers[1].job.fn == nil and sent[#sent].data.offers[1].job.coop == nil)
assert(fakeS.orders[1].job.coop == nil)
sent = {}
-- board update from server
handlers['ceCoopBoard']({ rev = 4, board = { { boardId = '9', kind = 'courier', convoyable = true, publishedBy = 'kB', publishedByName = 'Bob', state = 'open', summary = { title = 'Parcel', pay = 120 } } }, online = { { key = 'kB', name = 'Bob' } } })
local ps = coop.phoneState()
assert(#ps.offers == 1 and ps.offers[1].boardId == '9' and ps.offers[1].publisher == 'Bob' and ps.offers[1].mine == false)
-- stale board ignored
handlers['ceCoopBoard']({ rev = 2, board = {}, online = {} })
assert(#coop.phoneState().offers == 1)
-- claim success injects job
assert(coop.take('9') == true)
assert(sent[#sent].name == 'ceCoopBoardClaim' and sent[#sent].data.boardId == '9')
assert(coop.take('9') == false)
handlers['ceCoopClaimResult']({ boardId = '9', ok = true, job = { id = 'j', kind = 'food', from = { n = 'R', g = { 50, 14 } }, to = { n = 'C', g = { 50.1, 14.1 } }, km = 1, pay = 120 } })
assert(#taken == 1 and taken[1].id == 'j:coop:9' and taken[1].coop.boardId == '9' and taken[1].pay == 120)
-- claim rejected shows notice
handlers['ceCoopBoard']({ rev = 5, board = { { boardId = '10', kind = 'courier', publishedBy = 'kB', publishedByName = 'Bob', state = 'open', summary = {} } }, online = {} })
coop.take('10')
handlers['ceCoopClaimResult']({ boardId = '10', ok = false, err = 'taken' })
assert(coop.phoneState().notice:find('already taken'))
assert(#taken == 1)
-- failed injection closes the offer
takeOk = false
handlers['ceCoopBoard']({ rev = 6, board = { { boardId = '11', kind = 'courier', publishedBy = 'kB', publishedByName = 'Bob', state = 'open', summary = {} } }, online = {} })
coop.take('11')
sent = {}
handlers['ceCoopClaimResult']({ boardId = '11', ok = true, job = { id = 'j2', from = { n = 'R', g = { 50, 14 } }, to = { n = 'C', g = { 50.1, 14.1 } } } })
assert(sent[#sent].name == 'ceCoopBoardClose' and sent[#sent].data.outcome == 'failed')
takeOk = true
-- close once on job end
local job = { id = 'x', coop = { boardId = '9' } }
sent = {}
coop.onJobEnded(job, 'delivered')
coop.onJobEnded(job, 'delivered')
assert(#sent == 1 and sent[1].name == 'ceCoopBoardClose' and sent[1].data.outcome == 'delivered')
sent = {}
coop.onJobEnded({ id = 'plain' }, 'delivered')
assert(#sent == 0)
-- refusal
coop.reset()
sent = {}
handlers['ceCoopRefused']({ reason = 'version' })
assert(coop.active() == false and coop.phoneState().status == 'outdated')
coop.onWorldReady()
coop.tick(50)
assert(#sent == 0)
-- welcome reconciles expired job
coop.reset()
fakeS.orders = { { job = { id = 'old', coop = { boardId = '5' } } } }
handlers['ceCoopWelcome']({ proto = 1, serverId = 's1', playerKey = 'kA', rev = 7, board = {}, online = {}, config = {} })
assert(fakeS.orders[1].job.coop.expired == true)
assert(fakeS.orders[1].job.pay == nil)
-- strict no-op without BeamMP
_G.TriggerServerEvent = nil
_G.AddEventHandler = nil
coop.reset()
coop.tick(1)
assert(coop.active() == false and coop.phoneState() == nil)
print('coop-client task7 ok')

-- Task 8: real core wires coop without BeamMP
_G.TriggerServerEvent = nil
_G.AddEventHandler = nil
local core = require('cargoEarth/core')
assert(core.VERSION == '0.15.0-coop.2')
assert(type(core.takeJob) == 'function')
pcall(core.onUpdate, 0.016, 0.016)
print('coop-client task8 ok')
