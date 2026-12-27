local base = string.gsub(CARGO_EARTH_ROOT or '.', '\\', '/')
package.path = package.path .. ';' .. base .. '/coop/server/CargoEarthCoop/?.lua'
local CE = require('main')

local function offer(i)
  return { kind = 'courier', convoyable = true,
    summary = { title = 'Order ' .. i, from = { lat = 50.0, lon = 14.0, name = 'A' },
                to = { lat = 50.1, lon = 14.1, name = 'B' }, pay = 100 + i, distanceKm = 2 },
    job = { id = 'j' .. i, kind = 'food', pay = 100 + i } }
end
local cfg = { offerTtlSeconds = 600, claimOfflineTtlSeconds = 1800, maxOffersPerPublisher = 30 }

local st = CE.newState('srv1')
assert(st.schema == 1 and st.rev == 0 and st.seq == 0 and #st.offers == 0)
assert(CE.publish(st, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg) == true)
assert(#st.offers == 2 and st.rev == 1)
local v = CE.summaryView(st)
assert(#v == 2 and v[1].boardId == '1' and v[1].job == nil and v[1].summary.pay == 101)
assert(v[1].publishedByName == 'Alice' and v[1].state == 'open' and v[1].expiresAt == 1600)
-- republish replaces own open offers
assert(CE.publish(st, 'kA', 'Alice', { offer(3) }, 1010, cfg) == true)
assert(#st.offers == 1 and st.offers[1].boardId == '3' and st.seq == 3 and st.rev == 2)
-- claimed offers by others survive someone else's publish (marked claimed directly; CE.claim arrives in Task 3)
for _, o in ipairs(st.offers) do if o.boardId == '3' then o.state = 'claimed'; o.claimedBy = 'kB'; o.claimedByName = 'Bob' end end
assert(CE.publish(st, 'kA', 'Alice', { offer(4) }, 1030, cfg) == true)
local ids = {}
for _, o in ipairs(st.offers) do ids[o.boardId] = o end
assert(ids['3'] and ids['4'] and ids['3'].state == 'claimed' and #st.offers == 2)
-- validation
assert(select(2, CE.publish(st, 'kA', 'Alice', 'nope', 1040, cfg)) == 'bad_request')
assert(select(2, CE.publish(st, 'kA', 'Alice', { { kind = '', summary = {}, job = {} } }, 1040, cfg)) == 'bad_descriptor')
assert(select(2, CE.publish(st, 'kA', 'Alice', { { kind = 'courier', summary = 'x', job = {} } }, 1040, cfg)) == 'bad_descriptor')
local many = {}
for i = 1, 31 do many[i] = offer(i) end
assert(select(2, CE.publish(st, 'kA', 'Alice', many, 1040, cfg)) == 'too_many')
assert(#st.offers == 2) -- unchanged after rejected publish
-- deterministic player key, ip not visible
local k1, k2, k3 = CE.playerKey('Alice', '10.0.0.1'), CE.playerKey('Bob', '10.0.0.1'), CE.playerKey('Alice', '10.0.0.1')
assert(k1 == k3 and k1 ~= k2 and #k1 == 8 and not k1:find('10.0.0.1', 1, true))
print('coop-server task2 ok')
