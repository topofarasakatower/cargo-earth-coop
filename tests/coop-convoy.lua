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

-- Task 3: server runtime convoy events, broadcast views and chat announce
local function memfs()
  local files = {}
  return { files = files, read = function(p) return files[p] end, write = function(p, s) files[p] = s; return true end,
    remove = function(p) files[p] = nil end, rename = function(a, b) if files[a] == nil then return false end files[b] = files[a]; files[a] = nil; return true end }
end
local sent, chats = {}, {}
local mp = { GetPlayerName = function(pid) return ({ [1] = 'Alice', [2] = 'Bob', [3] = 'Cara' })[pid] end,
  GetPlayerIdentifiers = function(pid) return { ip = '10.0.0.' .. tostring(pid) } end,
  TriggerClientEvent = function(pid, event, data) sent[#sent + 1] = { pid = pid, event = event, data = data } end,
  SendChatMessage = function(pid, text) chats[#chats + 1] = { pid = pid, text = text } end }
local util = { JsonEncode = function(t) return t end, JsonDecode = function(d) return d end }
local now = 1000
local rt = CE.newRuntime({ mp = mp, util = util, fs = memfs(), now = function() return now end, statePath = 'state.json', log = function() end })
rt:boot()
rt:onHello(1, { proto = 1, addon = '0.15.0-coop.3' })
rt:onBoardPublish(1, { offers = { offer(1) } })
sent = {}; chats = {}
rt:onHello(2, { proto = 1, addon = '0.15.0-coop.3' })
local welcome
for _, m in ipairs(sent) do if m.event == 'ceCoopWelcome' and m.pid == 2 then welcome = m.data end end
assert(welcome and type(welcome.convoys) == 'table' and welcome.config.convoyTtlSeconds == 7200 and welcome.config.maxConvoySize == 4)
local bobKey = welcome.playerKey
-- claim reply carries convoyId; broadcast has convoys with no leaderJob; chat announce on create
sent = {}; chats = {}
rt:onBoardClaim(2, { boardId = '1' })
local claim, board
for _, m in ipairs(sent) do
  if m.event == 'ceCoopClaimResult' and m.pid == 2 then claim = m.data end
  if m.event == 'ceCoopBoard' and m.pid == 1 then board = m.data end
end
assert(claim.ok == true and claim.convoyId == 'c1' and claim.job.id == 'j1')
assert(board.rev and board.board[1].state == 'claimed' and #board.convoys == 1 and board.convoys[1].leaderJob == nil)
assert(board.convoys[1].members[1].key == bobKey and board.convoys[1].members[1].status == 'joined')
assert(#chats == 1 and chats[1].pid == -1 and chats[1].text:find('started a convoy', 1, true))
-- Cara joins via runtime: reply ceCoopConvoyJob only to requester, broadcast to all, chat announce
sent = {}; chats = {}
rt:onConvoyJoin(1, { convoyId = 'c1' })
local cj, b1, b2 = nil, nil, nil
for _, m in ipairs(sent) do if m.event == 'ceCoopConvoyJob' and m.pid == 1 then cj = m.data end
  if m.event == 'ceCoopBoard' and m.pid == 1 then b1 = m.data end
  if m.event == 'ceCoopBoard' and m.pid == 2 then b2 = m.data end end
assert(cj and cj.ok == true and cj.convoyId == 'c1' and cj.job.id == 'j1' and b1 and b2 and #b1.convoys[1].members == 2)
assert(#chats == 1 and chats[1].text:find('joined the convoy', 1, true))
-- join failure: full / gone / no session
sent = {}
rt:onConvoyJoin(1, { convoyId = 'c1' })               -- already member: idempotent success
assert(#sent >= 1 and sent[1].event == 'ceCoopConvoyJob' and sent[1].data.ok == true)
sent = {}
rt:onConvoyJoin(99, { convoyId = 'c1' })              -- unknown session: silence
assert(#sent == 0)
sent = {}
rt:onConvoyJoin(1, { convoyId = 'nope' })
assert(#sent >= 1 and sent[1].event == 'ceCoopConvoyJob' and sent[1].data.ok == false and sent[1].data.err == 'gone')
-- convoy update: no reply, broadcast; ending last member removes convoy and announces
sent = {}; chats = {}
rt:onConvoyUpdate(2, { convoyId = 'c1', status = 'delivered' })
assert(#sent >= 1 and sent[1].event == 'ceCoopBoard' and #sent[1].data.convoys == 1)
rt:onBoardClose(2, { boardId = '1', outcome = 'delivered' })   -- leader closes board offer -> convoy leader delivered
sent = {}
rt:onConvoyUpdate(1, { convoyId = 'c1', status = 'delivered' }) -- last member -> convoy removed
local removed
for _, m in ipairs(sent) do if m.event == 'ceCoopBoard' then removed = m.data end end
assert(removed and #removed.convoys == 0 and #chats >= 1 and chats[#chats].text:find('Convoy ended', 1, true))
-- disconnect marks member offline, reconnect restores joined, and reconnect persists
sent = {}
rt:onBoardPublish(2, { offers = { offer(2) } })
rt:onBoardClaim(2, { boardId = '2' })
local cid2; for _, m in ipairs(sent) do if m.event == 'ceCoopClaimResult' then cid2 = m.data.convoyId end end
rt:onConvoyJoin(1, { convoyId = cid2 })
rt:onDisconnect(1)
local members
for _, c in ipairs(rt.state.convoys) do if c.convoyId == cid2 then members = c.members end end
assert(members[2].status == 'offline')
sent = {}
rt:onHello(1, { proto = 1, addon = '0.15.0-coop.3' })
for _, c in ipairs(rt.state.convoys) do if c.convoyId == cid2 then members = c.members end end
assert(members[2].status == 'joined')
-- sweep announces ended convoys and persists; announce=false silences chat
chats = {}
now = 1000 + 7201
rt:onSweep()
assert(#rt.state.convoys == 0 and #chats == 1 and chats[1].text:find('Convoy ended', 1, true))
local quiet = CE.newRuntime({ mp = mp, util = util, fs = memfs(), now = function() return 1000 end, statePath = 'q.json', log = function() end, config = { announce = false } })
quiet:boot(); chats = {}
quiet:onHello(1, { proto = 1, addon = '0.15.0-coop.3' }); quiet:onHello(2, { proto = 1, addon = '0.15.0-coop.3' })
quiet:onBoardPublish(2, { offers = { offer(1) } }); quiet:onBoardClaim(2, { boardId = '1' })
assert(#chats == 0)
-- install registers the two new events and globals exist
assert(type(CE_onConvoyJoin) == 'function' and type(CE_onConvoyUpdate) == 'function')
local registered = {}
CE.install({ RegisterEvent = function(n) registered[#registered + 1] = n end, TriggerClientEvent = function() end }, util, { fs = memfs(), now = function() return 1 end, statePath = 'i.json', log = function() end })
assert(table.concat(registered, ',') == 'ceCoopHello,ceCoopTrafficJoin,ceCoopTrafficFrame,ceCoopBoardPublish,ceCoopBoardClaim,ceCoopBoardClose,ceCoopConvoyJoin,ceCoopConvoyUpdate,ceCoopSharedJoin,ceCoopSharedTransition,ceCoopSharedGrantAck,ceCoopMarketPublish,ceCoopMarketWithdraw,ceCoopMarketReserve,ceCoopMarketSellerConfirm,ceCoopMarketCommit,ceCoopMarketAbort,ceCoopMarketReceiptAck,onPlayerDisconnect,ceCoopSweep')
print('coop-convoy task3 ok')

-- task 4: client protocol helpers for convoy jobs
local P = require('cargoEarth/coop_protocol')
local truck = { id = 'd1>d2:gravel:1', from = { n = 'Quarry', g = { 50.1, 14.1 } }, to = { n = 'Site', g = { 50.2, 14.2 } },
  cargoName = 'Gravel', trailer = 'tipper', km = 40, pay = 4200, haul = { tier = 'semi', kind = 'dryBulk' }, paymentId = 'old', startedAt = 9,
  coop = { boardId = 'stale', convoyId = 'stale' }, fn = function() end }
local leader = P.claimJob('5', truck, 'c7')
assert(leader.coop.boardId == '5' and leader.coop.convoyId == 'c7' and leader.id == 'd1>d2:gravel:1:coop:5')
assert(leader.paymentId == nil and leader.startedAt == nil and leader.fn == nil)
local noConvoy = P.claimJob('5', truck)
assert(noConvoy.coop.boardId == '5' and noConvoy.coop.convoyId == nil)
local joiner = P.joinJob('c7', truck)
assert(joiner.id == 'd1>d2:gravel:1:convoy:c7' and joiner.coop.convoyId == 'c7' and joiner.coop.boardId == nil)
assert(joiner.coop ~= truck.coop and joiner.haul ~= truck.haul and joiner.paymentId == nil and joiner.startedAt == nil)
assert(joiner.fn == nil and joiner.pay == 4200 and joiner.haul.tier == 'semi')
assert(P.joinJob('c7', { from = {} }) == nil and P.joinJob('c7', 'nope') == nil)
assert(P.joinJob(12, { from = { n = 'A', g = { 1, 2 } }, to = { n = 'B', g = { 3, 4 } }, pay = 1 }).id == 'coop:convoy:12')
-- joinJob accepts numeric convoyId and always produces a string coop id
assert(P.joinJob(12, { from = { n = 'A', g = { 1, 2 } }, to = { n = 'B', g = { 3, 4 } } }).coop.convoyId == '12')
print('coop-convoy task4 ok')

-- task 5: client session convoys
local sent2, handlers2 = {}, {}
local tokenMsg, tokenN = {}, 0        -- one token map for both directions
local function token(t) tokenN = tokenN + 1; local k = 'tk' .. tokenN; tokenMsg[k] = t; return k end
_G.jsonEncode = function(t) return token(t) end
_G.jsonDecode = function(s) if type(s) == 'string' and tokenMsg[s] then return tokenMsg[s] end return s end
_G.TriggerServerEvent = function(name, data) sent2[#sent2 + 1] = { name = name, data = jsonDecode(data) } end
_G.AddEventHandler = function(name, fn) handlers2[name] = fn end
local function deliver(name, msg) local h = assert(handlers2[name], 'no handler ' .. name); h(token(msg)) end
package.loaded['cargoEarth/coop'] = nil
local coop = require('cargoEarth/coop')
local taken, takeOk = {}, true
local fakeS = { mode = 'trucking', job = nil, orders = {}, offers = {} }
local fakeCore = { takeJob = function(j) if not takeOk then return false end; taken[#taken + 1] = j; fakeS.job = j; return true end,
  generate = function() end }
coop.setup(fakeCore, fakeS, { inOwnCar = function() return true end })
coop.onWorldReady(); coop.tick(1)
assert(#sent2 == 1 and sent2[1].name == 'ceCoopHello' and sent2[1].data.proto == 1)
sent2 = {}
local bigSummary = { title = 'Gravel', from = { name = 'Quarry' }, to = { name = 'Site' }, pay = 4200 }
local leaderJob = { id = 'j1', kind = 'cargo', from = { n = 'Quarry', g = { 50.1, 14.1 } }, to = { n = 'Site', g = { 50.2, 14.2 } },
  cargoName = 'Gravel', pay = 4200, haul = { tier = 'semi', kind = 'dryBulk' } }
local function lastSent() return sent2[#sent2] end
local function countSent(name) local n = 0; for _, s in ipairs(sent2) do if s.name == name then n = n + 1 end end; return n end

-- 1. welcome projection
deliver('ceCoopWelcome', { proto = 1, serverId = 's', playerKey = 'kA', rev = 3, board = {}, config = { maxConvoySize = 4 },
  convoys = { { convoyId = 'c1', kind = 'trucking', summary = bigSummary, leaderKey = 'kB', leaderName = 'Bob', joinOpen = true,
    members = { { key = 'kB', name = 'Bob', status = 'joined' } } } } })
assert(coop.active())
local ps = coop.phoneState()
assert(#ps.convoys == 1 and ps.pendingConvoy == false)
local c = ps.convoys[1]
assert(c.leader == 'Bob' and c.isLeader == false and c.joinOpen == true and c.full == false and c.mine == nil)
assert(c.members[1].status == 'joined' and c.canJoin == true and c.pending == false)
-- 2. join sends claim
assert(coop.joinConvoy('c1') == true)
assert(lastSent().name == 'ceCoopConvoyJoin' and lastSent().data.convoyId == 'c1')
assert(coop.phoneState().pendingConvoy == true and coop.phoneState().convoys[1].canJoin == false)
local nBefore = #sent2
assert(coop.joinConvoy('c2') == false and #sent2 == nBefore)
-- 3. full error and busy player
deliver('ceCoopConvoyJob', { convoyId = 'c1', ok = false, err = 'full' })
assert(coop.phoneState().pendingConvoy == false and coop.phoneState().notice == 'Convoy is full.')
nBefore = #sent2
fakeS.job = {}
assert(coop.joinConvoy('c1') == false and #sent2 == nBefore)
assert(coop.phoneState().notice == 'Finish your active job first.')
fakeS.job = nil
-- 4. successful join injects a fresh job
assert(coop.joinConvoy('c1') == true)
deliver('ceCoopConvoyJob', { convoyId = 'c1', ok = true, job = leaderJob })
assert(#taken == 1)
assert(taken[1].id == 'j1:convoy:c1' and taken[1].coop.convoyId == 'c1' and taken[1].coop.boardId == nil)
assert(taken[1].paymentId == nil and taken[1].haul ~= leaderJob.haul)
assert(coop.phoneState().pendingConvoy == false)
fakeS.job = nil; taken = {}
print('coop-convoy task5a ok')

-- 5. failure errors map to notices
for _, case in ipairs({ { err = 'gone', text = 'Convoy has ended.' }, { err = 'closed', text = 'Convoy is no longer open.' }, { err = 'expired', text = 'Convoy expired.' } }) do
  assert(coop.joinConvoy('c1') == true)
  deliver('ceCoopConvoyJob', { convoyId = 'c1', ok = false, err = case.err })
  assert(coop.phoneState().notice == case.text and coop.phoneState().pendingConvoy == false)
end
-- 6. injection failure sends canceled update
takeOk = false
assert(coop.joinConvoy('c1') == true)
deliver('ceCoopConvoyJob', { convoyId = 'c1', ok = true, job = leaderJob })
assert(lastSent().name == 'ceCoopConvoyUpdate' and lastSent().data.convoyId == 'c1' and lastSent().data.status == 'canceled')
assert(coop.phoneState().notice == 'Cannot take this convoy job here (check your vehicle).')
takeOk = true; fakeS.job = nil
-- 7. job end for joiner sends only convoy update
sent2 = {}
coop.onJobEnded({ coop = { convoyId = 'c1' } }, 'delivered')
coop.onJobEnded({ coop = { convoyId = 'c1' } }, 'delivered')
assert(countSent('ceCoopConvoyUpdate') == 1 and countSent('ceCoopBoardClose') == 0)
assert(lastSent().data.convoyId == 'c1' and lastSent().data.status == 'delivered')
for _, oc in ipairs({ 'canceled', 'failed' }) do
  local job = { coop = { convoyId = 'c' .. oc } }
  coop.onJobEnded(job, oc); coop.onJobEnded(job, oc)
  assert(countSent('ceCoopConvoyUpdate') == (oc == 'failed' and 3 or 2) and lastSent().data.status == 'canceled')
end
nBefore = #sent2
coop.onJobEnded({ coop = { boardId = '5', convoyId = 'c9' } }, 'delivered')
assert(countSent('ceCoopBoardClose') == 1 and countSent('ceCoopConvoyUpdate') == 3 and #sent2 == nBefore + 1)
assert(lastSent().name == 'ceCoopBoardClose' and lastSent().data.outcome == 'delivered')
coop.onJobEnded({ coop = { boardId = '6', convoyId = 'c9' } }, 'delivered')
assert(lastSent().name == 'ceCoopBoardClose' and lastSent().data.boardId == '6' and lastSent().data.outcome == 'delivered')
-- 8. board update carries convoys
deliver('ceCoopBoard', { rev = 4, board = {}, online = { { key = 'kA', name = 'Alice' } }, convoys = {
  { convoyId = 'c2', kind = 'courier', summary = bigSummary, leaderKey = 'kA', leaderName = 'Alice', joinOpen = true,
    members = { { key = 'kA', name = 'Alice', status = 'joined' }, { key = 'kZ', name = 'Zed', status = 'delivered' } } } } })
ps = coop.phoneState()
local c2
for _, x in ipairs(ps.convoys) do if x.convoyId == 'c2' then c2 = x end end
assert(c2 and c2.isLeader == true and c2.mine == 'joined' and c2.members[2].name == 'Zed' and c2.members[2].status == 'delivered')
assert(c2.canJoin == false)
deliver('ceCoopBoard', { rev = 2, board = {}, convoys = {} })
assert(#coop.phoneState().convoys == 1)
-- 9. phone projection flags
local four = {}
for i = 1, 4 do four[i] = { key = 'k' .. i, name = 'P' .. i, status = 'joined' } end
deliver('ceCoopBoard', { rev = 5, board = {}, convoys = {
  { convoyId = 'cFull', kind = 'trucking', summary = bigSummary, leaderKey = 'kB', leaderName = 'Bob', joinOpen = true, members = four },
  { convoyId = 'cShut', kind = 'trucking', summary = bigSummary, leaderKey = 'kB', leaderName = 'Bob', joinOpen = false,
    members = { { key = 'kB', name = 'Bob', status = 'joined' } } } } })
ps = coop.phoneState()
assert(#ps.convoys == 2)
assert(ps.convoys[1].full == true and ps.convoys[1].canJoin == false)
assert(ps.convoys[2].joinOpen == false and ps.convoys[2].canJoin == false)
-- 10. pending timeout and reset
assert(coop.joinConvoy('cShut') == true)
coop.tick(11)
assert(coop.phoneState().pendingConvoy == false and coop.phoneState().notice == 'No answer from server.')
coop.reset()
assert(coop.active() == false)
deliver('ceCoopWelcome', { proto = 1, serverId = 's', playerKey = 'kA', rev = 6, board = {}, convoys = {}, config = { maxConvoySize = 4 } })
ps = coop.phoneState()
assert(coop.active() == true and #ps.convoys == 0 and ps.pendingConvoy == false)
print('coop-convoy task5b ok')

-- review fixes: rejoin reconciliation, invalid payload, dedupe reset, pending guards
sent2 = {}
fakeS.job = nil; fakeS.orders = {}; takeOk = true
assert(coop.joinConvoy('cBad') == true)
deliver('ceCoopConvoyJob', { convoyId = 'cBad', ok = true, job = { from = {} } })
assert(coop.phoneState().notice == 'Invalid convoy job from server.')
assert(countSent('ceCoopConvoyUpdate') == 1 and lastSent().data.convoyId == 'cBad' and lastSent().data.status == 'canceled')
-- a successful join clears the v: dedupe, so an earlier end of the same convoy id does not mute the next one
assert(coop.joinConvoy('c1') == true)
deliver('ceCoopConvoyJob', { convoyId = 'c1', ok = true, job = leaderJob })
taken = {}; fakeS.job = nil
coop.onJobEnded({ coop = { convoyId = 'c1' } }, 'delivered')
assert(countSent('ceCoopConvoyUpdate') == 2 and lastSent().data.status == 'delivered')
assert(coop.joinConvoy('c1') == true)
deliver('ceCoopConvoyJob', { convoyId = 'c1', ok = true, job = leaderJob })
fakeS.job = nil
sent2 = {}
coop.onJobEnded({ coop = { convoyId = 'c1' } }, 'delivered')
assert(countSent('ceCoopConvoyUpdate') == 1 and lastSent().data.status == 'delivered')
-- take and join refuse each other while the other request is pending
sent2 = {}
assert(coop.joinConvoy('c9') == true)
assert(coop.take('5') == false and #sent2 == 1)
deliver('ceCoopConvoyJob', { convoyId = 'c9', ok = false, err = 'gone' })
assert(coop.take('5') == true)
sent2 = {}
assert(coop.joinConvoy('c9') == false and #sent2 == 0)
deliver('ceCoopClaimResult', { boardId = '5', ok = false, err = 'gone' })
-- welcome reconciles convoy memberships whose local job ended while away
coop.reset(); sent2 = {}
fakeS.orders = { { job = { coop = { convoyId = 'cKeep' } } } }; fakeS.job = fakeS.orders[1].job
local welcomeConvoys = {
  { convoyId = 'cLead', boardId = '7', kind = 'trucking', summary = bigSummary, leaderKey = 'kA', leaderName = 'Alice', joinOpen = true,
    members = { { key = 'kA', name = 'Alice', status = 'joined' } } },
  { convoyId = 'cGone', boardId = '8', kind = 'trucking', summary = bigSummary, leaderKey = 'kB', leaderName = 'Bob', joinOpen = true,
    members = { { key = 'kB', name = 'Bob', status = 'joined' }, { key = 'kA', name = 'Alice', status = 'offline' } } },
  { convoyId = 'cKeep', boardId = '9', kind = 'trucking', summary = bigSummary, leaderKey = 'kB', leaderName = 'Bob', joinOpen = true,
    members = { { key = 'kB', name = 'Bob', status = 'joined' }, { key = 'kA', name = 'Alice', status = 'joined' } } } }
local function welcomeMsg(id, convoysList) return { proto = 1, serverId = id, playerKey = 'kA', rev = 3, board = {},
  convoys = convoysList, config = { maxConvoySize = 4 } } end
deliver('ceCoopWelcome', welcomeMsg('s', welcomeConvoys))
assert(countSent('ceCoopBoardClose') == 1 and countSent('ceCoopConvoyUpdate') == 1)
assert(sent2[1].name == 'ceCoopBoardClose' and sent2[1].data.boardId == '7' and sent2[1].data.outcome == 'failed')
assert(sent2[2].name == 'ceCoopConvoyUpdate' and sent2[2].data.convoyId == 'cGone' and sent2[2].data.status == 'canceled')
deliver('ceCoopWelcome', welcomeMsg('s', welcomeConvoys))
assert(countSent('ceCoopBoardClose') == 1 and countSent('ceCoopConvoyUpdate') == 1, 'same server: no duplicate reports')
deliver('ceCoopWelcome', welcomeMsg('s2', welcomeConvoys))
assert(countSent('ceCoopBoardClose') == 2 and countSent('ceCoopConvoyUpdate') == 2, 'new server id clears dedupe memory')
print('coop-convoy task5c ok')
