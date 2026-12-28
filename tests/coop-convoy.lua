-- Cargo Earth Co-op phase 2: server convoy ops, convoy runtime events, client protocol and session.
local base = string.gsub(CARGO_EARTH_ROOT or '.', '\\', '/')
package.path = package.path .. ';' .. base .. '/coop/server/CargoEarthCoop/?.lua'
local CE = require('main')
local cfg = { offerTtlSeconds = 600, claimOfflineTtlSeconds = 1800, maxOffersPerPublisher = 30,
  convoyTtlSeconds = 7200, maxConvoySize = 2, maxConvoys = 2 }
local function offer(i, convoyable)
  return { kind = 'courier', convoyable = convoyable ~= false,
    summary = { title = 'Order ' .. i, from = { lat = 50, lon = 14, name = 'A' }, to = { lat = 51, lon = 14.1, name = 'B' }, pay = 100 + i, distanceKm = 2 },
    job = { id = 'j' .. i, kind = 'food', pay = 100 + i, from = { n = 'A', g = { 50, 14 } }, to = { n = 'B', g = { 51, 14.1 } } } }
end

-- Task 1: convoy config, state, claim opens convoy, convoyView, convoyJoin
assert(CE.config.convoyTtlSeconds == 7200 and CE.config.maxConvoySize == 4 and CE.config.maxConvoys == 32 and CE.config.announce == true)
local st = CE.newState('srv')
assert(st.schema == 1 and st.convoySeq == 0 and #st.convoys == 0 and #st.offers == 0)
assert(CE.publish(st, 'kA', 'Alice', { offer(1), offer(2), offer(3, false) }, 1000, cfg))
local ok, job, cid = CE.claim(st, 'kB', 'Bob', '1', 1010, cfg)
assert(ok == true and job.id == 'j1' and cid == 'c1' and #st.convoys == 1)
local c = st.convoys[1]
assert(c.convoyId == 'c1' and c.boardId == '1' and c.kind == 'courier' and c.leaderKey == 'kB' and c.leaderName == 'Bob')
assert(c.leaderJob.id == 'j1' and c.joinOpen == true and c.createdAt == 1010 and c.expiresAt == 8210)
assert(#c.members == 1 and c.members[1].key == 'kB' and c.members[1].status == 'joined' and c.members[1].joinedAt == 1010)
-- same-claimer retry returns the same convoy id
local ok2, job2, cid2 = CE.claim(st, 'kB', 'Bob', '1', 1020, cfg)
assert(ok2 == true and job2.id == 'j1' and cid2 == 'c1' and #st.convoys == 1)
-- non-convoyable offer claims without a convoy
local ok3, _, cid3 = CE.claim(st, 'kA', 'Alice', '3', 1030, cfg)
assert(ok3 == true and cid3 == nil and #st.convoys == 1)
-- convoyView hides leaderJob and lists members
local v = CE.convoyView(st)
assert(#v == 1 and v[1].convoyId == 'c1' and v[1].leaderJob == nil and v[1].members[1].name == 'Bob' and v[1].joinOpen == true)
-- join by another player, maxConvoySize enforced, unknown/closed errors
local p2 = CE.newState('srv2'); CE.publish(p2, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, c2 = CE.claim(p2, 'kA', 'Alice', '1', 1000, cfg)
local j, lj = CE.convoyJoin(p2, 'kB', 'Bob', c2, 1010, cfg)
assert(j == true and lj.id == 'j1' and #p2.convoys[1].members == 2 and p2.convoys[1].members[2].status == 'joined')
assert(CE.convoyJoin(p2, 'kB', 'Bob', c2, 1020, cfg) == true)                      -- member retry is idempotent
assert(select(2, CE.convoyJoin(p2, 'kC', 'Cara', c2, 1030, cfg)) == 'full')       -- maxConvoySize = 2
assert(select(2, CE.convoyJoin(p2, 'kC', 'Cara', 'nope', 1030, cfg)) == 'gone')
assert(select(2, CE.convoyJoin(p2, 'kC', 'Cara', c2, 9000, cfg)) == 'expired' and #p2.convoys == 0) -- TTL 7200
-- maxConvoys caps convoy creation but the claim still succeeds
local m = CE.newState('srv3')
CE.publish(m, 'kA', 'Alice', { offer(1), offer(2), offer(3) }, 1000, cfg)
assert(select(3, CE.claim(m, 'kA', 'Alice', '1', 1000, cfg)) == 'c1')
assert(select(3, CE.claim(m, 'kA', 'Alice', '2', 1000, cfg)) == 'c2')
local okc, _, cidc = CE.claim(m, 'kA', 'Alice', '3', 1000, cfg)
assert(okc == true and cidc == nil and #m.convoys == 2)
print('coop-convoy task1 ok')
