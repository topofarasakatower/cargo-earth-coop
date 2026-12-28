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

-- Task 2: status updates, leader close sync, disconnect/reconnect, sweep, old state
-- status updates and leader close sync
local s = CE.newState('s'); CE.publish(s, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg)
local _, _, cid = CE.claim(s, 'kA', 'Alice', '1', 1000, cfg)
CE.convoyJoin(s, 'kB', 'Bob', cid, 1010, cfg)
assert(CE.convoyUpdate(s, 'kA', cid, 'delivered', 1020, cfg) == true)
assert(s.convoys[1].joinOpen == true and s.convoys[1].members[1].status == 'delivered')
assert(select(2, CE.convoyUpdate(s, 'kC', cid, 'delivered', 1025, cfg)) == 'not_yours')
assert(select(2, CE.convoyUpdate(s, 'kB', cid, 'bogus', 1025, cfg)) == 'bad_status')
assert(CE.convoyUpdate(s, 'kB', cid, 'canceled', 1030, cfg) == true and #s.convoys == 0) -- all done -> removed
assert(CE.convoyUpdate(s, 'kB', cid, 'delivered', 1040, cfg) == true)                     -- unknown convoy is idempotent
-- leader cancels: joinOpen false, members keep being tracked; leader's next publish keeps the convoy
local l = CE.newState('l'); CE.publish(l, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg)
local _, _, lc = CE.claim(l, 'kA', 'Alice', '1', 1000, cfg)
CE.convoyJoin(l, 'kB', 'Bob', lc, 1010, cfg)
assert(CE.close(l, 'kA', '1', 'canceled', 1020, cfg) == true)
assert(l.convoys[1].joinOpen == false and l.convoys[1].members[1].status == 'canceled' and l.convoys[1].members[2].status == 'joined')
assert(select(2, CE.convoyJoin(l, 'kC', 'Cara', lc, 1030, cfg)) == 'closed')
CE.publish(l, 'kA', 'Alice', { offer(3) }, 1040, cfg)          -- reopened offer '1' was replaced by Alice's publish
assert(#l.convoys == 1 and l.convoys[1].members[2].key == 'kB')
-- leader delivers removes the offer and marks leader delivered; joiner's update then closes the convoy
local d = CE.newState('d'); CE.publish(d, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, dc = CE.claim(d, 'kA', 'Alice', '1', 1000, cfg); CE.convoyJoin(d, 'kB', 'Bob', dc, 1010, cfg)
assert(CE.close(d, 'kA', '1', 'delivered', 1020, cfg) == true)
assert(#d.offers == 0 and #d.convoys == 1 and d.convoys[1].members[1].status == 'delivered')
assert(CE.convoyUpdate(d, 'kB', dc, 'delivered', 1030, cfg) == true and #d.convoys == 0)
-- disconnect marks offline, reconnect restores joined
local o = CE.newState('o'); CE.publish(o, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, oc = CE.claim(o, 'kA', 'Alice', '1', 1000, cfg); CE.convoyJoin(o, 'kB', 'Bob', oc, 1010, cfg)
assert(CE.convoyDisconnect(o, 'kB', 1020) == true and o.convoys[1].members[2].status == 'offline')
assert(CE.convoyDisconnect(o, 'kB', 1030) == false)
assert(CE.convoyReconnect(o, 'kB', 1040) == true and o.convoys[1].members[2].status == 'joined')
-- sweep: offline beyond claimOfflineTtlSeconds counts as canceled and closes an all-done convoy
local w = CE.newState('w'); CE.publish(w, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, wc = CE.claim(w, 'kA', 'Alice', '1', 1000, cfg); CE.convoyJoin(w, 'kB', 'Bob', wc, 1010, cfg)
assert(CE.close(w, 'kA', '1', 'delivered', 1020, cfg) == true)
CE.convoyDisconnect(w, 'kB', 1030)
assert(CE.sweep(w, 1030 + 1799, cfg, { kB = 1030 }) == false and #w.convoys == 1)
assert(CE.sweep(w, 1030 + 1800, cfg, { kB = 1030 }) == true)
assert(#w.convoys == 0 and #w.offers == 0)
-- sweep: convoy TTL removes an active convoy even when members are online
local t = CE.newState('t'); CE.publish(t, 'kA', 'Alice', { offer(1) }, 1000, cfg)
CE.claim(t, 'kA', 'Alice', '1', 1000, cfg)
assert(CE.sweep(t, 1000 + 7200, cfg, {}) == false and CE.sweep(t, 1000 + 7201, cfg, {}) == true and #t.convoys == 0)
-- sweep: offline leader becomes canceled -> joinOpen false, joined member keeps convoy alive
local f = CE.newState('f'); CE.publish(f, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, fc = CE.claim(f, 'kA', 'Alice', '1', 1000, cfg); CE.convoyJoin(f, 'kB', 'Bob', fc, 1010, cfg)
CE.convoyDisconnect(f, 'kA', 1020)
assert(CE.sweep(f, 1020 + 1800, cfg, { kA = 1020 }) == true)
assert(#f.convoys == 1 and f.convoys[1].joinOpen == false and f.convoys[1].members[1].status == 'canceled' and f.convoys[1].members[2].status == 'joined')
-- old phase-1 state without convoys/convoySeq validates
assert(CE.validState({ schema = 1, serverId = 'x', rev = 0, seq = 0, offers = {} }) == true)
print('coop-convoy task2 ok')
