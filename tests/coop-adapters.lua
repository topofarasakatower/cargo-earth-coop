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
local towJob = { id = 'tow:1', kind = 'tow', cargoName = 'Tow a broken-down car', tow = { class = 'light', cars = { 'covet' }, wrecks = { 'front' }, borrow = true },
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
