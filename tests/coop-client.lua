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
