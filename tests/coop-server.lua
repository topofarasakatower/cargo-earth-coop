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
rt:onHello(1, { proto = 1, addon = '0.15.0-coop.2' })
local w
for _, m in ipairs(mp.sent) do if m.event == 'ceCoopWelcome' then w = m end end
assert(w and w.pid == 1 and w.data.playerKey == CE.playerKey('Alice', '10.0.0.1'))
assert(w.data.online[1].name == 'Alice' and #w.data.board == 0 and w.data.config.offerTtlSeconds == 600)
rt:onHello(2, { proto = 1, addon = '0.15.0-coop.2' })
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
rt:onHello(2, { proto = 1, addon = '0.15.0-coop.2' })
rt:onBoardPublish(1, { offers = { desc } })
rt:onBoardClaim(2, { boardId = '3' })
now = 5000 + 1801
mp.sent = {}
rt:onSweep()
assert(#mp.sent == 0) -- Bob online again, claim kept (broadcast only when changed)
-- too-large publish gets ceCoopBoardError
local rt2 = CE.newRuntime({ mp = mp, util = { JsonEncode = function(t) if t.big then return string.rep('x', 70000) end return t end, JsonDecode = function(d) return d end },
  fs = memfs(), now = function() return 1 end, statePath = 'x.json', log = function() end })
rt2:boot(); rt2:onHello(1, { proto = 1, addon = '0.15.0-coop.2' }); mp.sent = {}
rt2:onBoardPublish(1, { big = true, offers = {} })
assert(mp.sent[#mp.sent].event == 'ceCoopBoardError' and mp.sent[#mp.sent].data.err == 'too_large')
-- bad descriptor reported back
mp.sent = {}
rt2:onBoardPublish(1, { offers = { { kind = '' } } })
assert(mp.sent[#mp.sent].event == 'ceCoopBoardError' and mp.sent[#mp.sent].data.err == 'bad_descriptor')
-- a pid sent as a string in a later event still matches the session opened under its numeric pid
mp.names[7] = 'Cara'; mp.ips[7] = '10.0.0.3'
rt2:onHello(7, { proto = 1, addon = '0.15.0-coop.2' })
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
