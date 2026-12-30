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
local sharedSource = { job = truck, stage = 'loaded', rev = 4,
  members = { { key = 'bob', name = 'Bob', role = 'crew', status = 'joined' } } }
local sharedCopy = P.sharedJobCopy('shared-1', sharedSource, 'bob')
assert(sharedCopy and sharedCopy.id == 'shared:shared-1' and sharedCopy.coop.sharedJobId == 'shared-1')
assert(sharedCopy.coop.role == 'crew' and sharedCopy.coop.stage == 'loaded' and sharedCopy.coop.rev == 4)
assert(sharedCopy.paymentId == nil and sharedCopy.startedAt == nil and sharedSource.job.coop == nil)
assert(P.sharedJobCopy('shared-1', {}, 'bob') == nil)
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
local appliedGrants = {}
local importedMarket = {}
local marketSettlements = {}
local fakeCore = { generate = function() generated = generated + 1 end,
  coopMarketExportCar = function(id, txId)
    if id == nil then assert(txId == 'market_tx_recover') else assert(id == 'garage-7') end
    return { model = 'pigeon', name = 'Pigeon',
    km = 12, condition = 0.9, config = { private = true }, fleetId = id } end,
  coopMarketImportCar = function(car, txId)
    importedMarket[txId] = (importedMarket[txId] or 0) + 1
    return true, { txId = txId, fleetId = 'imported-1', status = 'imported' }
  end,
  coopMarketSettle = function(txId, role, amount)
    marketSettlements[#marketSettlements + 1] = { txId = txId, role = role, amount = amount }
    return true
  end,
  takeJob = function(j) taken[#taken + 1] = j; return takeOk end,
  applySharedGrant = function(grant)
    appliedGrants[#appliedGrants + 1] = grant
    return true
  end }
local fakeS = { mode = 'courier', job = nil, orders = { { job = {} } },
  offers = { { id = 'a', cargoName = 'Pie', from = { n = 'R', g = { 50, 14 } }, to = { n = 'C', g = { 50.1, 14.1 } }, km = 1, pay = 90 } } }
coop.setup(fakeCore, fakeS, { inOwnCar = function() return true end })
assert(coop.active() == false and coop.phoneState() == nil)
coop.tick(1)
assert(coop.phoneState() ~= nil and coop.phoneState().status == 'unavailable')
assert(#sent == 0)
coop.onWorldReady()
coop.tick(1)
assert(#sent == 1 and sent[1].name == 'ceCoopHello' and sent[1].data.proto == 1 and sent[1].data.addon == '0.15.0-coop.3')
coop.tick(2)
assert(#sent == 1)
-- welcome
handlers['ceCoopWelcome']({ proto = 1, serverId = 's1', playerKey = 'kA', rev = 3, board = {}, online = { { key = 'kA', name = 'Alice' } }, config = {} })
assert(coop.active() == true and coop.phoneState().status == 'active')
assert(coop.trafficConnection() == nil and not coop.trafficSend('ceCoopTrafficJoin', {enabled = true}),
  'an older server cannot silently start independent multiplayer traffic')
handlers.ceCoopWelcome({proto = 1, serverId = 's1', playerKey = 'kA', rev = 3,
  config = {trafficSync = 1, trafficToken = 'traffic-session'}})
assert(coop.trafficConnection().token == 'traffic-session')
assert(coop.trafficSend('ceCoopTrafficJoin', {enabled = true}))
assert(sent[#sent].name == 'ceCoopTrafficJoin' and sent[#sent].data.enabled)
assert(not coop.trafficSend('arbitraryEvent', {}))
local receivedTraffic = {}
fakeCore.environment = {receiveTraffic = function(event, m) receivedTraffic[#receivedTraffic + 1] = {event, m} end}
handlers.ceCoopTrafficRole(jsonEncode({token = 'traffic-session', epoch = 1, leader = true}))
handlers.ceCoopTrafficFrame(jsonEncode({token = 'traffic-session', epoch = 1, seq = 1, cars = {}}))
handlers.ceCoopTrafficFrame(string.rep('x', 98305))
assert(#receivedTraffic == 2 and receivedTraffic[1][1] == 'ceCoopTrafficRole'
  and receivedTraffic[2][1] == 'ceCoopTrafficFrame', 'bounded BeamMP events reach the environment session')
fakeCore.environment = nil
handlers['ceCoopMarketState']({ listings = { { listingId = 'ml1', ownerKey = 'kB', ownerName = 'Bob', rev = 1,
  state = 'open', expiresAt = 1200, summary = { model = 'pigeon', name = 'Pigeon', price = 1200, km = 12, condition = 0.9 } } },
  transactions = {} })
assert(coop.marketState().listings[1].listingId == 'ml1')
assert(coop.phoneState().market.listings[1].listingId == 'ml1',
  'the phone snapshot includes synchronized Marketplace listings')
fakeCore.G = { carInfo = function(model, key)
  assert(model == 'pigeon' and key == '', 'co-op photos resolve the installed model, not remote image paths')
  return { preview = '/vehicles/pigeon/default.jpg' }
end }
local photoState = coop.marketState()
assert(photoState.listings[1].info and photoState.listings[1].info.preview == '/vehicles/pigeon/default.jpg',
  'co-op cards receive a locally resolved vehicle-selector photo')
photoState.listings[1].info.preview = 'changed'
assert(coop.marketState().listings[1].info.preview == '/vehicles/pigeon/default.jpg',
  'phone decoration is independent of synchronized listing state')
fakeCore.G.carInfo = function() return nil end
assert(coop.marketState().listings[1].info == nil, 'missing local mods keep the silhouette')
fakeCore.G.carInfo = function() error('catalog unavailable') end
assert(coop.marketState().listings[1].info == nil, 'catalog errors do not break Marketplace state')
fakeCore.G = nil
handlers['ceCoopMarketState']({ listings = { { listingId = 'ml1', ownerKey = 'kB', ownerName = 'Bob', rev = 1,
  state = 'open', expiresAt = 1200, summary = { model = 'pigeon', name = 'Pigeon', price = 1200, km = 12, condition = 0.9 } } },
  transactions = {
  { txId = 'market_tx_1', listingId = 'ml1', status = 'committed', buyer = true, seller = false, amount = 1200 },
} })
assert(marketSettlements[1] and marketSettlements[1].role == 'buyer' and marketSettlements[1].amount == 1200)
assert(sent[#sent].name == 'ceCoopMarketReceiptAck' and sent[#sent].data.txId == 'market_tx_1')
handlers['ceCoopMarketResult']({ action = 'publish', result = { listingId = 'ml1' }, err = nil })
assert(coop.marketState().result.action == 'publish' and coop.marketState().result.result.listingId == 'ml1')
handlers['ceCoopMarketTransfer']({ txId = 'market_tx_in', car = { model = 'pigeon', physicalDamage = { secret = true } } })
assert(importedMarket.market_tx_in == 1 and sent[#sent].name == 'ceCoopMarketCommit'
  and coop.marketState().transfer.car.physicalDamage == nil, 'buyer imports sanitized transfer before commit')
sent = {}
assert(coop.publishMarket('garage-7', 1200) == true)
assert(sent[1].name == 'ceCoopMarketPublish' and sent[1].data.model == 'pigeon')
assert(sent[1].data.price == 1200 and sent[1].data.config == nil and sent[1].data.fleetId == nil)
assert(coop.withdrawMarket('ml-owned') == true and sent[2].name == 'ceCoopMarketWithdraw')
assert(coop.reserveMarket('ml1', 1, 'market_tx_1') == true)
assert(sent[3].name == 'ceCoopMarketReserve' and sent[3].data.txId == 'market_tx_1')
assert(coop.confirmMarketSeller('market_tx_1', 1, 'garage-7') == true)
assert(sent[4].name == 'ceCoopMarketSellerConfirm' and sent[4].data.car.model == 'pigeon')
assert(sent[4].data.car.config and sent[4].data.car.fleetId == nil,
  'confirm payload config=' .. tostring(sent[4].data.car.config) .. ', fleet=' .. tostring(sent[4].data.car.fleetId))
assert(coop.confirmMarketSeller('market_tx_recover', 1) == true
  and sent[#sent].name == 'ceCoopMarketSellerConfirm'
  and sent[#sent].data.car.fleetId == nil, 'seller can retransmit a saved transfer after reconnect')
sent = {}
handlers['ceCoopMarketState']({ listings = { { listingId = 'ml-recover', ownerKey = 'kA', ownerName = 'Alice',
  rev = 1, state = 'reserved', expiresAt = 1200, summary = { model = 'pigeon', name = 'Pigeon',
    price = 1200, km = 12, condition = 0.9 } } },
  transactions = { { txId = 'market_tx_recover', listingId = 'ml-recover', status = 'confirmed',
    buyer = false, seller = true, amount = 1200 } } })
assert(coop.marketState().listings[1] and coop.marketState().transactions[1],
  'recovery snapshot was rejected by the client sanitizer')
assert(sent[#sent].name == 'ceCoopMarketSellerConfirm' and sent[#sent].data.txId == 'market_tx_recover',
  'confirmed seller transaction resumes after welcome snapshot')
assert(coop.commitMarket('market_tx_1') == true and sent[2].name == 'ceCoopMarketCommit')
assert(coop.abortMarket('market_tx_1') == true and sent[3].name == 'ceCoopMarketAbort')
local grant = { jobId = 'sj1', grantId = 'sj1:pay:kA', amount = 51, title = 'Parcel' }
handlers['ceCoopSharedGrant'](grant)
assert(#appliedGrants == 1 and appliedGrants[1].grantId == grant.grantId and appliedGrants[1].amount == 51,
  'shared grant must be applied to this career before acknowledging')
assert(sent[#sent] and sent[#sent].name == 'ceCoopSharedGrantAck'
  and sent[#sent].data.grantId == grant.grantId, 'successful wallet application is acknowledged')
handlers['ceCoopSharedGrant'](grant)
assert(#appliedGrants == 1, 'replayed grant must not be applied twice')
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
assert(core.VERSION == '0.15.0-coop.3')
assert(type(core.takeJob) == 'function')
pcall(core.onUpdate, 0.016, 0.016)
print('coop-client task8 ok')

-- Marketplace listings expose only bounded public summary fields.
do
  local listing, err = P.marketListing({
    model = 'pigeon', name = 'Blue Pigeon', price = 12000, km = 1450, condition = 0.82,
    specs = { powerKw = 45, weightKg = 760 }, defects = 'Worn tires',
    config = { private = true }, fleetId = 'local-only', damageFile = 'local.json',
  })
  assert(listing and not err and listing.model == 'pigeon' and listing.price == 12000)
  assert(listing.specs.powerKw == 45 and listing.defects == 'Worn tires')
  assert(listing.config == nil and listing.fleetId == nil and listing.damageFile == nil)
  assert(P.marketListing({ model = 'pigeon', name = 'Pigeon', price = -1 }) == nil)
  assert(P.marketListing({ model = 'pigeon', name = string.rep('x', 300), price = 1 }) == nil)
end
print('coop-client marketplace listing validation ok')
