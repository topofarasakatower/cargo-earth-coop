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

-- claim / close / sweep
local s2 = CE.newState('srv2')
CE.publish(s2, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg)   -- boards 1, 2
local ok, job = CE.claim(s2, 'kB', 'Bob', '1', 1010, cfg)
assert(ok == true and job.id == 'j1' and job.pay == 101)
local own = s2.offers[1]
assert(own.state == 'claimed' and own.claimedBy == 'kB' and own.claimedByName == 'Bob' and own.claimedAt == 1010)
-- second claimer loses
local ok2, err2 = CE.claim(s2, 'kA', 'Alice', '1', 1011, cfg)
assert(ok2 == nil and err2 == 'taken')
-- same claimer retry is idempotent and gets the job again
local ok3, job3 = CE.claim(s2, 'kB', 'Bob', '1', 1012, cfg)
assert(ok3 == true and job3.id == 'j1')
-- gone
local okG, errG = CE.claim(s2, 'kB', 'Bob', '999', 1013, cfg)
assert(okG == nil and errG == 'gone')
-- expired open offer is removed on claim attempt
local s3 = CE.newState('srv3')
CE.publish(s3, 'kA', 'Alice', { offer(1) }, 1000, cfg)  -- expires 1600
local okE, errE = CE.claim(s3, 'kB', 'Bob', '1', 1601, cfg)
assert(okE == nil and errE == 'expired' and #s3.offers == 0)
-- numeric boardId accepted
local s3b = CE.newState('srv3b')
CE.publish(s3b, 'kA', 'Alice', { offer(1) }, 1000, cfg)
assert(CE.claim(s3b, 'kB', 'Bob', 1, 1010, cfg) == true)

-- close: not yours
local s4 = CE.newState('srv4')
CE.publish(s4, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg)
CE.claim(s4, 'kB', 'Bob', '1', 1010, cfg)
assert(select(2, CE.close(s4, 'kA', '1', 'delivered', 1020, cfg)) == 'not_yours')
-- close canceled reopens with refreshed TTL and keeps job
assert(CE.close(s4, 'kB', '1', 'canceled', 1030, cfg) == true)
local o1 = s4.offers[1]
assert(o1.state == 'open' and o1.claimedBy == nil and o1.expiresAt == 1630 and o1.job.id == 'j1')
-- close delivered removes; closing again is an idempotent no-op
CE.claim(s4, 'kA', 'Alice', '1', 1040, cfg)
assert(CE.close(s4, 'kA', '1', 'delivered', 1050, cfg) == true)
assert(#s4.offers == 1 and s4.offers[1].boardId == '2')
assert(CE.close(s4, 'kA', '1', 'delivered', 1051, cfg) == true)
assert(CE.close(s4, 'kA', '999', 'failed', 1052, cfg) == true)
-- failed also removes
CE.claim(s4, 'kB', 'Bob', '2', 1060, cfg)
assert(CE.close(s4, 'kB', '2', 'failed', 1070, cfg) == true)
assert(#s4.offers == 0)

-- sweep: remove expired open, keep fresh claimed, release offline claims past TTL
local s5 = CE.newState('srv5')
CE.publish(s5, 'kA', 'Alice', { offer(1), offer(2), offer(3) }, 1000, cfg) -- expires 1600
CE.claim(s5, 'kB', 'Bob', '1', 1010, cfg)
CE.claim(s5, 'kC', 'Cara', '2', 1010, cfg)
local changed = CE.sweep(s5, 1601, cfg, { kB = 500, kC = 1600 })
assert(changed == true)
local left = {}
for _, o in ipairs(s5.offers) do left[o.boardId] = o end
assert(left['3'] == nil and left['1'] ~= nil and left['2'] ~= nil)
-- later Bob goes past offline TTL
assert(CE.sweep(s5, 2301, cfg, { kB = 500, kC = 1600 }) == true)
left = {}
for _, o in ipairs(s5.offers) do left[o.boardId] = o end
assert(left['1'] == nil and left['2'] ~= nil)
-- Cara reconnects: offlineSince cleared -> claim kept
assert(CE.sweep(s5, 5000, cfg, {}) == false and #s5.offers == 1)
-- sweep without claims: all open expired removed
local s6 = CE.newState('srv6')
CE.publish(s6, 'kA', 'Alice', { offer(1) }, 1000, cfg)
assert(CE.sweep(s6, 1500, cfg, {}) == false)
assert(CE.sweep(s6, 1700, cfg, {}) == true and #s6.offers == 0)
print('coop-server task3 ok')

-- store: atomic save, rotation, .bak fallback
local function memfs()
  local files = {}
  return { files = files,
    read = function(p) return files[p] end,
    write = function(p, s) files[p] = s; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if files[a] == nil then return false end files[b] = files[a]; files[a] = nil; return true end,
  }
end
local st2 = CE.newState('srvX'); st2.rev = 7; st2.offers = { { boardId = '1' } }
local fs = memfs()
local enc = function(t) return 'JSON(' .. tostring(t.rev) .. ',' .. #t.offers .. ')' end
local dec = function(s)
  local rev, n = s:match('^JSON%((%d+),(%d+)%)$')
  if not rev then return nil end
  local st = CE.newState('srvX'); st.rev = tonumber(rev)
  for i = 1, tonumber(n) do st.offers[i] = { boardId = tostring(i) } end
  return st
end
assert(CE.saveState(fs, 'p/state.json', st2, enc) == true)
assert(fs.files['p/state.json'] == 'JSON(7,1)')
local loaded, src = CE.loadState(fs, 'p/state.json', dec)
assert(src == 'main' and loaded.rev == 7 and #loaded.offers == 1)
-- second save rotates old main into .bak
st2.rev = 8
assert(CE.saveState(fs, 'p/state.json', st2, enc) == true)
assert(fs.files['p/state.json'] == 'JSON(8,1)' and fs.files['p/state.json.bak'] == 'JSON(7,1)')
-- corrupt main falls back to bak
fs.files['p/state.json'] = 'garbage'
local l2, s2src = CE.loadState(fs, 'p/state.json', dec)
assert(s2src == 'bak' and l2.rev == 7)
-- both corrupt -> nil
fs.files['p/state.json.bak'] = 'garbage2'
local l3, s3src = CE.loadState(fs, 'p/state.json', dec)
assert(l3 == nil and s3src == nil)
-- invalid schema rejected
fs.files['p/state.json'] = 'JSON(9,0)'; fs.files['p/state.json.bak'] = nil
local l4 = CE.loadState(fs, 'p/state.json', function() local s = CE.newState('x'); s.schema = 99; return s end)
assert(l4 == nil)
-- write failure reports false
local badfs = memfs(); badfs.write = function() return false end
assert(CE.saveState(badfs, 'p/state.json', st2, enc) == false)
print('coop-server task4 ok')

-- runtime: sessions, hello/welcome/refusal, publish, claim, close, disconnect, sweep, size cap
local function fakeMP()
  local mp = { sent = {}, names = { [1] = 'Alice', [2] = 'Bob' }, ips = { [1] = '10.0.0.1', [2] = '10.0.0.1' } }
  function mp.GetPlayerName(pid) return mp.names[pid] end
  function mp.GetPlayerIdentifiers(pid) return { ip = mp.ips[pid] } end
  function mp.TriggerClientEvent(pid, event, data) mp.sent[#mp.sent + 1] = { pid = pid, event = event, data = data } end
  return mp
end
local fakeUtil = {
  JsonDecode = function(d) return d end,
  JsonEncode = function(t) if type(t) == 'table' and t.schema then return 'STATE' end return t end,
}
local fsm = memfs(); local now = 1000; local mp = fakeMP()
local rt = CE.newRuntime({ mp = mp, util = fakeUtil, fs = fsm, now = function() return now end,
  statePath = 'st.json', log = function() end })
assert(rt:boot() == true and fsm.files['st.json'] ~= nil)
-- wrong version refused
rt:onHello(1, { proto = 1, addon = 'wrong' })
assert(mp.sent[#mp.sent].event == 'ceCoopRefused' and mp.sent[#mp.sent].data.reason == 'version')
-- hello welcome
mp.sent = {}
rt:onHello(1, { proto = 1, addon = '0.15.0-coop.3' })
local w
for _, m in ipairs(mp.sent) do if m.event == 'ceCoopWelcome' then w = m end end
assert(w and w.pid == 1 and w.data.playerKey == CE.playerKey('Alice', '10.0.0.1'))
assert(w.data.online[1].name == 'Alice' and #w.data.board == 0 and w.data.config.offerTtlSeconds == 600)
rt:onHello(2, { proto = 1, addon = '0.15.0-coop.3' })
-- publish by Alice (pid 1) broadcasts to both
mp.sent = {}
local desc = { kind = 'courier', convoyable = true, summary = { title = 'Order', pay = 100 }, job = { id = 'j1', kind = 'food' } }
rt:onBoardPublish(1, { offers = { desc } })
assert(#mp.sent == 2)
local board
for _, m in ipairs(mp.sent) do if m.event == 'ceCoopBoard' and m.pid == 2 then board = m.data end end
assert(board and board.board[1].boardId == '1' and board.board[1].job == nil and board.rev == 1)
-- unknown session ignored
mp.sent = {}
rt:onBoardPublish(99, { offers = { desc } })
assert(#mp.sent == 0)
-- Bob claims
mp.sent = {}
rt:onBoardClaim(2, { boardId = '1' })
local res
for _, m in ipairs(mp.sent) do if m.event == 'ceCoopClaimResult' then res = m end end
assert(res and res.pid == 2 and res.data.ok == true and res.data.job.id == 'j1')
-- Alice's second claim attempt gets taken
rt:onBoardClaim(1, { boardId = '1' })
local last = mp.sent[#mp.sent]
assert(last.event == 'ceCoopClaimResult' and last.pid == 1 and last.data.ok == false and last.data.err == 'taken')
-- Bob delivers: board empties
mp.sent = {}
rt:onBoardClose(2, { boardId = '1', outcome = 'delivered' })
assert(#mp.sent == 2 and mp.sent[#mp.sent].event == 'ceCoopBoard' and #mp.sent[#mp.sent].data.board == 0)
-- publish again, Bob claims, disconnects, sweep after TTL removes claim and broadcasts
rt:onBoardPublish(1, { offers = { desc } })
rt:onBoardClaim(2, { boardId = '2' })
rt:onDisconnect(2); now = 1000 + 1801
mp.sent = {}
rt:onSweep()
assert(#mp.sent == 1 and mp.sent[1].event == 'ceCoopBoard' and mp.sent[1].pid == 1 and #mp.sent[1].data.board == 0)
-- rejoin clears offlineSince and offers work again
now = 5000
rt:onHello(2, { proto = 1, addon = '0.15.0-coop.3' })
rt:onBoardPublish(1, { offers = { desc } })
rt:onBoardClaim(2, { boardId = '3' })
now = 5000 + 1801
mp.sent = {}
rt:onSweep()
assert(#mp.sent == 0) -- Bob online again, claim kept (broadcast only when changed)
-- too-large publish gets ceCoopBoardError
local rt2 = CE.newRuntime({ mp = mp, util = { JsonEncode = function(t) if t.big then return string.rep('x', 70000) end return t end, JsonDecode = function(d) return d end },
  fs = memfs(), now = function() return 1 end, statePath = 'x.json', log = function() end })
rt2:boot(); rt2:onHello(1, { proto = 1, addon = '0.15.0-coop.3' }); mp.sent = {}
rt2:onBoardPublish(1, { big = true, offers = {} })
assert(mp.sent[#mp.sent].event == 'ceCoopBoardError' and mp.sent[#mp.sent].data.err == 'too_large')
-- bad descriptor reported back
mp.sent = {}
rt2:onBoardPublish(1, { offers = { { kind = '' } } })
assert(mp.sent[#mp.sent].event == 'ceCoopBoardError' and mp.sent[#mp.sent].data.err == 'bad_descriptor')
-- a pid sent as a string in a later event still matches the session opened under its numeric pid
mp.names[7] = 'Cara'; mp.ips[7] = '10.0.0.3'
rt2:onHello(7, { proto = 1, addon = '0.15.0-coop.3' })
rt2:onBoardPublish('7', { offers = { desc } })
local pidBoard = rt2.state.offers[#rt2.state.offers].boardId
mp.sent = {}
rt2:onBoardClaim('7', { boardId = pidBoard })
assert(mp.sent[1] and mp.sent[1].event == 'ceCoopClaimResult' and mp.sent[1].data.ok == true and mp.sent[1].pid == 7)
mp.sent = {}
rt2:onBoardClose('7', { boardId = pidBoard, outcome = 'delivered' })
assert(#mp.sent >= 1 and mp.sent[1].event == 'ceCoopBoard')
mp.sent = {}
rt2:onDisconnect('7')
assert(#mp.sent == 1 and mp.sent[1].event == 'ceCoopBoard' and rt2.offlineSince[CE.playerKey('Cara', '10.0.0.3')] == 1)
print('coop-server task5 ok')

-- Canonical shared jobs have one server-owned revision and one individual payout grant per crew member.
do
  local st = CE.newState('shared')
  local cfg = { maxOffersPerPublisher = 30, offerTtlSeconds = 600, maxConvoySize = 4 }
  assert(CE.publish(st, 'alice', 'Alice', { offer(1) }, 100, cfg))
  local shared, err = CE.createSharedJob(st, 'alice', 'Alice', '1', 100, cfg)
  assert(shared and not err and shared.jobId and shared.stage == 'accepted' and shared.rev == 1)
  assert(#st.sharedJobs == 1, 'one accepted offer creates one canonical shared job')
  local same, sameErr = CE.createSharedJob(st, 'alice', 'Alice', '1', 101, cfg)
  assert(same and not sameErr and same.jobId == shared.jobId and #st.sharedJobs == 1,
    'retrying the leader claim returns the existing shared job')

  local joined, joinErr = CE.joinSharedJob(st, 'bob', 'Bob', shared.jobId, 102, cfg)
  assert(joined and not joinErr and #joined.members == 2 and joined.members[2].key == 'bob')
  local joinedRev = joined.rev
  local joinedAgain, retryErr = CE.joinSharedJob(st, 'bob', 'Bob', shared.jobId, 103, cfg)
  assert(joinedAgain and not retryErr and #joinedAgain.members == 2, 'join retries do not duplicate crew')
  local outsider, outsiderErr = CE.joinSharedJob(st, 'carol', 'Carol', 'missing', 104, cfg)
  assert(not outsider and outsiderErr == 'gone')

  local atPickup, transitionErr = CE.transitionSharedJob(st, 'bob', shared.jobId, joinedRev, 'at_pickup', 105, cfg)
  assert(atPickup and not transitionErr and atPickup.stage == 'at_pickup' and atPickup.rev == joinedRev + 1)
  local duplicate, duplicateErr = CE.transitionSharedJob(st, 'bob', shared.jobId, joinedRev, 'at_pickup', 106, cfg)
  assert(duplicate and not duplicateErr and duplicate.rev == atPickup.rev, 'repeating an accepted transition is idempotent')
  local stale, staleErr = CE.transitionSharedJob(st, 'alice', shared.jobId, joinedRev, 'loaded', 107, cfg)
  assert(not stale and staleErr == 'stale')
  local skipped, skippedErr = CE.transitionSharedJob(st, 'alice', shared.jobId, atPickup.rev, 'at_delivery', 108, cfg)
  assert(not skipped and skippedErr == 'invalid_transition')
  local stranger, strangerErr = CE.transitionSharedJob(st, 'mallory', shared.jobId, atPickup.rev, 'loaded', 109, cfg)
  assert(not stranger and strangerErr == 'not_member')
  local loaded = assert(CE.transitionSharedJob(st, 'alice', shared.jobId, atPickup.rev, 'loaded', 110, cfg))
  local atDelivery = assert(CE.transitionSharedJob(st, 'bob', shared.jobId, loaded.rev, 'at_delivery', 111, cfg))
  assert(atDelivery.stage == 'at_delivery' and atDelivery.rev == 5)

  local grants = assert(CE.finishSharedJob(st, shared.jobId, 'delivered', 101, 112))
  assert(#grants == 2 and grants[1].key == 'alice' and grants[1].amount == 51
    and grants[2].key == 'bob' and grants[2].amount == 50, 'even split remainder goes to leader')
  local replay = assert(CE.finishSharedJob(st, shared.jobId, 'delivered', 101, 113))
  assert(#replay == 2 and replay[1].grantId == grants[1].grantId and replay[2].grantId == grants[2].grantId,
    'terminal retry returns the same grants')
  local conflict, conflictErr = CE.finishSharedJob(st, shared.jobId, 'canceled', 101, 114)
  assert(not conflict and conflictErr == 'terminal')
  local view = assert(CE.sharedJobView(st.sharedJobs[1], 'bob'))
  assert(view.jobId == shared.jobId and view.members[2].mine and not view.grants,
    'shared job view is member-scoped and does not expose the grant ledger')
end
print('coop-server shared-job pure operations ok')

-- Invalid payout must not make an otherwise active shared job terminal.
do
  local st = CE.newState('shared-invalid-pay')
  local cfg = { maxOffersPerPublisher = 30, offerTtlSeconds = 600, maxConvoySize = 4 }
  assert(CE.publish(st, 'alice', 'Alice', { offer(1) }, 100, cfg))
  local job = assert(CE.createSharedJob(st, 'alice', 'Alice', '1', 101, cfg))
  local grants, err = CE.finishSharedJob(st, job.jobId, 'delivered', 'not-a-number', 102)
  assert(not grants and err == 'invalid_pay')
  assert(job.status == 'active' and job.outcome == nil and job.rev == 1 and #job.grants == 0)
end
print('coop-server shared-job invalid payout guard ok')

-- Schema-1 legacy state remains loadable and canonical shared jobs retain unacknowledged grants.
do
  local legacy = { schema = 1, serverId = 'legacy', rev = 0, seq = 0, offers = {} }
  assert(CE.validState(legacy), 'old schema-1 state without shared fields remains valid')
  local malformed = CE.newState('malformed')
  malformed.sharedJobs = 'not-a-table'
  assert(not CE.validState(malformed), 'sharedJobs must be a table when present')
  malformed = CE.newState('malformed-seq')
  malformed.sharedSeq = 'not-a-number'
  assert(not CE.validState(malformed), 'sharedSeq must be numeric when present')

  local st = CE.newState('shared-persist')
  local cfg = { maxOffersPerPublisher = 30, offerTtlSeconds = 600, maxConvoySize = 4 }
  assert(CE.publish(st, 'alice', 'Alice', { offer(2) }, 100, cfg))
  local job = assert(CE.createSharedJob(st, 'alice', 'Alice', '1', 101, cfg))
  local _, _, bob = CE.joinSharedJob(st, 'bob', 'Bob', job.jobId, 102, cfg)
  local rev = job.rev
  for _, action in ipairs({ 'at_pickup', 'loaded', 'at_delivery' }) do
    job = assert(CE.transitionSharedJob(st, 'alice', job.jobId, rev, action, 103, cfg))
    rev = job.rev
  end
  local grants = assert(CE.finishSharedJob(st, job.jobId, 'delivered', 100, 104))
  assert(#grants == 2 and bob == nil, 'shared job has two crew grants before persistence')

  local files, tokens, tokenId = {}, {}, 0
  local function clone(value, seen)
    if type(value) ~= 'table' then return value end
    seen = seen or {}
    if seen[value] then return seen[value] end
    local copy = {}; seen[value] = copy
    for k, v in pairs(value) do copy[clone(k, seen)] = clone(v, seen) end
    return copy
  end
  local fs = {
    read = function(path) return files[path] end,
    write = function(path, value) files[path] = value; return true end,
    remove = function(path) files[path] = nil end,
    rename = function(from, to)
      if files[from] == nil then return false end
      files[to], files[from] = files[from], nil
      return true
    end,
  }
  local encode = function(value)
    tokenId = tokenId + 1
    local token = 'state-' .. tokenId
    tokens[token] = clone(value)
    return token
  end
  local decode = function(token) return clone(tokens[token]) end
  assert(CE.saveState(fs, 'shared.json', st, encode))
  local loaded = assert(CE.loadState(fs, 'shared.json', decode))
  assert(#loaded.sharedJobs == 1 and #loaded.sharedJobs[1].grants == 2,
    'pending per-member payout grants survive server persistence')
  assert(loaded.sharedJobs[1].grants[1].grantId == grants[1].grantId
    and loaded.sharedJobs[1].grants[2].grantId == grants[2].grantId)
end
print('coop-server shared-job persistence ok')

-- Marketplace state is additive to schema 1 and transactions replay only to their participants.
do
  local legacy = { schema = 1, serverId = 'market-legacy', rev = 4, seq = 2, offers = {} }
  assert(CE.validState(legacy), 'old schema-1 state remains valid without Marketplace fields')
  local st = CE.newState('market')
  assert(type(st.marketListings) == 'table' and type(st.marketTransactions) == 'table')

  local listing = assert(CE.marketPublish(st, 'seller', 'Seller', {
    model = 'pigeon', name = 'Pigeon', price = 1200, km = 12, condition = 0.9,
    specs = { power = 45 }, defects = {},
  }, 100, { marketListingTtlSeconds = 600 }))
  assert(listing.listingId and listing.ownerKey == 'seller' and listing.state == 'open')
  assert(CE.marketWithdraw(st, 'other', listing.listingId) == nil, 'only the owner can withdraw')

  local reserve, reserveErr = CE.marketReserve(st, 'buyer', listing.listingId, listing.rev, 'tx-1', 200)
  assert(reserve and not reserveErr and reserve.status == 'reserved')
  local replay = assert(CE.marketReserve(st, 'buyer', listing.listingId, listing.rev, 'tx-1', 201))
  assert(replay.txId == reserve.txId and #st.marketTransactions == 1, 'reserve replay is idempotent')
  assert(CE.marketReserve(st, 'buyer-2', listing.listingId, listing.rev, 'tx-2', 202) == nil,
    'a reserved listing cannot be reserved twice')
  assert(CE.marketSellerConfirm(st, 'seller', 'tx-1', 203, listing.rev))
  local committed = assert(CE.marketCommit(st, 'buyer', 'tx-1', 204))
  assert(committed.status == 'committed')
  assert(CE.marketCommit(st, 'buyer', 'tx-1', 205).status == 'committed', 'commit replay is idempotent')
  assert(CE.marketReceipt(st, 'buyer', 'tx-1') and not CE.marketReceipt(st, 'other', 'tx-1'),
    'transaction receipt is participant-scoped')
  assert(CE.marketAck(st, 'buyer', 'tx-1') and not CE.marketAck(st, 'other', 'tx-1'))

  local expiring = assert(CE.marketPublish(st, 'seller', 'Seller', {
    model = 'pigeon', name = 'Old Pigeon', price = 10, km = 0, condition = 1,
  }, 300, { marketListingTtlSeconds = 10 }))
  local stale, staleErr = CE.marketReserve(st, 'buyer', expiring.listingId, expiring.rev, 'tx-stale', 311)
  assert(not stale and staleErr == 'expired', 'expired listing cannot be reserved')

  local malformed = CE.newState('market-malformed')
  malformed.marketListings = 'not-a-table'
  assert(not CE.validState(malformed), 'Marketplace state is validated')
end
print('coop-server Marketplace pure operations ok')

-- Marketplace runtime accepts only authenticated bounded actions and replies to transaction participants.
do
  local mp = fakeMP()
  local now, fs = 500, memfs()
  local marketUtil = { JsonDecode = function(d) return d end, JsonEncode = function() return 'market-json' end }
  local rt = CE.newRuntime({ mp = mp, util = marketUtil, fs = fs, now = function() return now end,
    statePath = 'market-runtime.json', log = function() end })
  rt:boot()
  rt:onHello(1, { proto = 1, addon = '0.15.0-coop.3' })
  rt:onHello(2, { proto = 1, addon = '0.15.0-coop.3' })
  mp.sent = {}
  rt:onMarketPublish(99, { model = 'pigeon', name = 'Pigeon', price = 100, km = 1, condition = 1 })
  assert(#mp.sent == 0, 'unauthed publisher is ignored')
  rt:onMarketPublish(1, { model = 'pigeon', name = 'Pigeon', price = 100, km = 1, condition = 1,
    specs = { private = string.rep('x', 500) }, config = { private = true } })
  local listing = rt.state.marketListings[1]
  assert(listing and listing.summary.specs.private == nil and listing.summary.config == nil)
  rt:onMarketReserve(2, { listingId = listing.listingId, listingRev = listing.rev, txId = 'purchase-1' })
  rt:onMarketSellerConfirm(1, { txId = 'purchase-1', listingRev = listing.rev, car = { model = 'pigeon' } })
  rt:onMarketCommit(2, { txId = 'purchase-1' })
  local buyerReceipt = rt:marketStateFor(CE.playerKey('Bob', '10.0.0.1'))
  local otherReceipt = rt:marketStateFor('not-a-participant')
  assert(#buyerReceipt.transactions == 1 and #otherReceipt.transactions == 0)
  assert(rt.state.marketTransactions[1].status == 'committed')
end
print('coop-server Marketplace runtime ok')
