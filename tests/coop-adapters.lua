-- Cargo Earth Co-op phase 3: taxi and tow board adapters (protocol, publishing, injection).
local base = string.gsub(CARGO_EARTH_ROOT or '.', '\\', '/')
package.path = package.path .. ';' .. base .. '/coop/server/CargoEarthCoop/?.lua'

-- Task 1: protocol descriptors for taxi and tow
local P = require('cargoEarth/coop_protocol')
local taxiJob = { id = 'taxi:address:1>sight:2', kind = 'taxi', cargo = 'passengers', cargoName = '2 passengers', handling = 'Fragile',
  taxi = { people = 2, mode = 'rush', fare = { fare = 300 }, pickupRoadKm = 0.5 }, pay = 335,
  from = { id = 'address:1', n = 'Main St 1', town = 'X', g = { 50, 14 } }, to = { id = 'sight:2', n = 'Museum', town = 'X', g = { 50.05, 14.05 } },
  km = 4, minutes = 10, fuelAllowance = 20, carBonus = 15, paymentId = 'd1', startedAt = 123 }
local taxi = assert(P.descriptor('taxi', taxiJob))
assert(taxi.kind == 'taxi' and taxi.convoyable == false)
assert(taxi.summary.title == '2 passengers' and taxi.summary.pay == 335 and taxi.summary.distanceKm == 4)
assert(taxi.summary.requirements == 'Taxi, 2 seats')
assert(taxi.summary.from.name == 'Main St 1' and taxi.summary.to.name == 'Museum')
assert(taxi.job.paymentId == nil and taxi.job.startedAt == nil and taxi.job.taxi.people == 2)
local one = P.descriptor('taxi', { cargoName = 'Passenger', taxi = { people = 1 }, pay = 50, km = 2,
  from = { n = 'A', g = { 50, 14 } }, to = { n = 'B', g = { 50.1, 14.1 } } })
assert(one.summary.requirements == 'Taxi, 1 seat')
local towJob = { id = 'tow:1', kind = 'tow', cargoName = 'Tow a broken-down car', tow = { class = 'light', cars = { 'covet' }, wrecks = { 'front' } },
  from = { id = 'tow:1', n = 'Roadside', g = { 50, 14 } }, to = { id = 'garage:1', n = 'Workshop', g = { 50.1, 14.1 } }, passenger = nil,
  pay = 300, km = 12, paymentId = 'x' }
local tow = assert(P.descriptor('trucking', towJob))
assert(tow.kind == 'tow' and tow.convoyable == true and tow.summary.requirements == 'Tow hitch')
assert(tow.summary.title == 'Tow a broken-down car' and tow.summary.pay == 300 and tow.summary.distanceKm == 12)
assert(tow.job.tow.class == 'light' and tow.job.paymentId == nil)
local function towReq(class) local j = {}; for k, v in pairs(towJob) do j[k] = v end; j.tow = { class = class, cars = { 'covet' } }; return assert(P.descriptor('trucking', j)).summary.requirements end
assert(towReq('small') == 'Tow hitch, small car trailer' and towReq('heavy') == 'Tractor, flatbed' and towReq('odd') == 'Tow hitch')
-- taxi claims never carry a convoy id; tow claims can
local cj = assert(P.claimJob('7', taxiJob))
assert(cj.coop.boardId == '7' and cj.coop.convoyId == nil and cj.id == 'taxi:address:1>sight:2:coop:7')
local tj = assert(P.joinJob('c3', towJob))
assert(tj.coop.convoyId == 'c3' and tj.coop.boardId == nil and tj.id == 'tow:1:convoy:c3' and tj.paymentId == nil)
print('coop-adapters task1 ok')

-- Task 2: client publishes taxi and tow offers
local taxiJob2 = { id = 'taxi:address:3>sight:4', kind = 'taxi', cargo = 'passengers', cargoName = 'Passenger',
  taxi = { people = 1, mode = 'standard', fare = { fare = 80 } }, pay = 90,
  from = { id = 'address:3', n = 'Side St', g = { 50, 14 } }, to = { id = 'sight:4', n = 'Station', g = { 50.02, 14.02 } }, km = 2 }
local sentA, handlersA, tokenA, tokenN = {}, {}, {}, 0
local function tok(t) tokenN = tokenN + 1; local k = 'atk' .. tokenN; tokenA[k] = t; return k end
_G.jsonEncode = function(t) return tok(t) end
_G.jsonDecode = function(s) if type(s) == 'string' and tokenA[s] then return tokenA[s] end return s end
_G.TriggerServerEvent = function(name, data) sentA[#sentA + 1] = { name = name, data = jsonDecode(data) } end
_G.AddEventHandler = function(name, fn) handlersA[name] = fn end
local function deliverA(name, msg) local h = assert(handlersA[name], 'no handler ' .. name); h(tok(msg)) end
local function lastA() return sentA[#sentA] end
local function countA(name) local n = 0; for _, s in ipairs(sentA) do if s.name == name then n = n + 1 end end; return n end
package.loaded['cargoEarth/coop'] = nil
local coopA = require('cargoEarth/coop')
local takenA, takeOkA = {}, true
local fakeSA = { mode = 'taxi', job = nil, orders = {}, offers = {} }
local fakeCoreA = { takeJob = function(j) if not takeOkA then return false end; takenA[#takenA + 1] = j; fakeSA.job = j; return true end,
  generate = function() end }
coopA.setup(fakeCoreA, fakeSA, { inOwnCar = function() return true end })
coopA.onWorldReady(); coopA.tick(1)
deliverA('ceCoopWelcome', { proto = 1, serverId = 's', playerKey = 'kA', rev = 1, board = {}, convoys = {}, online = {}, config = {} })
assert(coopA.active())
sentA = {}
-- taxi mode: two taxi offers published, non-convoyable
fakeSA.mode = 'taxi'; fakeSA.offers = { taxiJob, taxiJob2 }
coopA.publishOffers()
assert(lastA().name == 'ceCoopBoardPublish' and #lastA().data.offers == 2)
for _, d in ipairs(lastA().data.offers) do assert(d.kind == 'taxi' and d.convoyable == false) end
-- trucking mode: tow offer published as convoyable tow
fakeSA.mode = 'trucking'; fakeSA.offers = { towJob }
coopA.publishOffers()
assert(#lastA().data.offers == 1 and lastA().data.offers[1].kind == 'tow' and lastA().data.offers[1].convoyable == true)
-- bus mode: nothing published
fakeSA.mode = 'bus'; fakeSA.offers = { towJob }
coopA.publishOffers()
assert(lastA().name == 'ceCoopBoardPublish' and #lastA().data.offers == 0)
-- claiming a taxi ride injects the coop copy through the existing claim-result path
fakeSA.mode = 'trucking'; fakeSA.offers = {}
assert(coopA.take('5') == true)
deliverA('ceCoopClaimResult', { boardId = '5', ok = true, job = taxiJob })
assert(#takenA == 1 and takenA[1].id == taxiJob.id .. ':coop:5' and takenA[1].coop.boardId == '5' and takenA[1].coop.convoyId == nil)
assert(countA('ceCoopBoardClose') == 0 and coopA.phoneState().pending == false)
print('coop-adapters task2 ok')

-- Review fixes: a published tow job has no borrowed-trailer legs; each claimer adds them for its own trailer/position
local towRules = require('cargoEarth/tow')
local function makeTow(pay, minutes, pickupKm)
  return { id = 'tow:9', kind = 'tow', cargoName = 'Tow a broken-down car', trailer = 'cartrailer', km = 12,
    tow = { class = 'light', cars = { 'covet' }, wrecks = { 'front' } },
    from = { id = 'tow:9', n = 'Roadside', g = { 50, 14 } }, to = { id = 'garage:1', n = 'Workshop', g = { 50.1, 14.1 } },
    pay = pay, minutes = minutes, pickupKm = pickupKm, paymentId = 'x', startedAt = 9 }
end
local basePay, baseMinutes = towRules.pay('light', 12), towRules.minutes('light', 12, 3)
local pubTow = makeTow(basePay, baseMinutes, 3)
towRules.borrow(pubTow, 50, 14)   -- publisher has no trailer coupled: workshop is 3 straight km away
assert(pubTow.tow.borrow == true and pubTow.tow.stage == 'shop' and pubTow.pay > basePay)
assert(pubTow.tow.base.pay == basePay and pubTow.tow.base.minutes == baseMinutes and pubTow.tow.base.pickupKm == 3)
local td = assert(P.descriptor('trucking', pubTow))
assert(td.kind == 'tow' and td.convoyable == true)
assert(td.job.tow.borrow == nil and td.job.tow.stage == nil and td.job.tow.base == nil and td.job.borrowKm == nil)
assert(td.job.pay == basePay and td.job.minutes == baseMinutes and td.job.pickupKm == 3 and td.summary.pay == basePay)
-- a trailerless claimer / convoy joiner gets the legs computed from their own position on their own copy only
local joinTow = assert(P.joinJob('c9', td.job))
towRules.borrow(joinTow, 51, 15)
assert(joinTow.tow.borrow == true and joinTow.tow.stage == 'shop' and joinTow.pay > basePay and joinTow.tow.base.pay == basePay)
assert(td.job.tow.borrow == nil and td.job.pay == basePay, 'the board copy stays un-borrowed for the next joiner')
assert(pubTow.tow.borrow == true and pubTow.pay > basePay, 'the publisher offer is untouched')
-- legacy board payload without tow.base falls back to the pure tow rules
local legacy = makeTow(999, 999, 40)
legacy.tow.borrow, legacy.tow.stage, legacy.borrowKm = true, 'shop', 20
local ld = assert(P.descriptor('trucking', legacy))
assert(ld.job.tow.borrow == nil and ld.job.pay == basePay and ld.job.minutes == towRules.minutes('light', 12, 0))
assert(ld.job.pickupKm == nil and ld.job.borrowKm == nil)
-- non-borrowed tow offers publish as they are (claimer with own trailer adds nothing)
local ownTow = makeTow(basePay, baseMinutes, 3)
local od = assert(P.descriptor('trucking', ownTow))
assert(od.job.pay == basePay and od.job.minutes == baseMinutes and od.job.pickupKm == 3 and od.job.tow.borrow == nil)
print('coop-adapters review ok')
