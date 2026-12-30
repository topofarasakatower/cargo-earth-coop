-- Two-client loopback: real server runtime + real client module, connected by an in-memory queue.
local base = string.gsub(CARGO_EARTH_ROOT or '.', '\\', '/')
package.path = package.path .. ';' .. base .. '/coop/server/CargoEarthCoop/?.lua'
local CE = require('main')

-- shared JSON token transport: every encoded value is a short string token
local tokens, tok = {}, 0
local function encode(t) tok = tok + 1; local k = 't' .. tok; tokens[k] = t; return k end
local function decode(s) if type(s) == 'string' and tokens[s] then return tokens[s] end return s end
_G.jsonEncode, _G.jsonDecode = encode, decode

local queue, clients, byPid, handlers, current, sentLog, chats = {}, {}, {}, {}, nil, {}, {}
local rt, now = nil, 1000

local function push(ev) queue[#queue + 1] = ev end
_G.TriggerServerEvent = function(name, data)
  push({ dir = 'c2s', pid = current, event = name, data = data })
  if current ~= nil then
    sentLog[current] = sentLog[current] or {}
    table.insert(sentLog[current], name)
  end
end
_G.AddEventHandler = function(name, fn) handlers[current][name] = fn end

local function newClient(pid, name, mode)
  local S = { mode = mode or 'trucking', job = nil, orders = {}, offers = {}, personal = { money = 1000 } }
  local self = { pid = pid, name = name, S = S, handlers = {}, takeOk = true, marketImports = {} }
  handlers[pid] = self.handlers
  function self.takeJob(job)
    if not self.takeOk or S.job then return false end
    S.job = job; S.orders[#S.orders + 1] = { job = job, phase = 'toPickup' }; return true
  end
  function self.generate() end
  function self.importMarketCar(car, txId)
    self.marketImports[txId] = (self.marketImports[txId] or 0) + 1
    return true, { txId = txId, fleetId = 'imported-' .. txId, status = 'imported' }
  end
  function self.enter() current = pid; return self end
  package.loaded['cargoEarth/coop'] = nil
  local coop = require('cargoEarth/coop')
  coop.setup({ takeJob = self.takeJob, generate = self.generate, coopMarketImportCar = self.importMarketCar }, S,
    { inOwnCar = function() return true end })
  self.coop = coop
  clients[#clients + 1] = self; byPid[pid] = self
  return self
end

local function memfs()
  local files = {}
  return {
    files = files,
    read = function(p) return files[p] end,
    write = function(p, s) files[p] = s; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if files[a] == nil then return false end files[b] = files[a]; files[a] = nil; return true end,
  }
end

local function newServer(fs)
  local mp = {
    TriggerClientEvent = function(pid, event, data) push({ dir = 's2c', pid = pid, event = event, data = data }) end,
    GetPlayerName = function(pid) local c = byPid[pid]; return c and c.name or ('P' .. tostring(pid)) end,
    GetPlayerIdentifiers = function(pid) return { ip = '10.0.0.' .. tostring(pid) } end,
    SendChatMessage = function(pid, text) chats[#chats + 1] = text end,
  }
  local r = CE.newRuntime({ mp = mp, util = { JsonEncode = encode, JsonDecode = decode }, fs = fs or memfs(),
    now = function() return now end, statePath = 'state.json', log = function() end })
  r:boot()
  return r
end

local methods = { ceCoopHello = 'onHello', ceCoopBoardPublish = 'onBoardPublish', ceCoopBoardClaim = 'onBoardClaim',
  ceCoopBoardClose = 'onBoardClose', ceCoopConvoyJoin = 'onConvoyJoin', ceCoopConvoyUpdate = 'onConvoyUpdate',
  ceCoopSharedJoin = 'onSharedJoin', ceCoopSharedTransition = 'onSharedTransition',
  ceCoopSharedGrantAck = 'onSharedGrantAck', ceCoopMarketPublish = 'onMarketPublish',
  ceCoopMarketReserve = 'onMarketReserve', ceCoopMarketSellerConfirm = 'onMarketSellerConfirm',
  ceCoopMarketCommit = 'onMarketCommit' }

local function flush()
  local n = 0
  while #queue > 0 do
    n = n + 1; assert(n < 2000, 'loopback queue did not drain')
    local ev = table.remove(queue, 1)
    if ev.dir == 'c2s' then
      current = ev.pid
      local m = assert(methods[ev.event], 'unknown c2s event ' .. tostring(ev.event))
      rt[m](rt, ev.pid, ev.data)
    else
      local target = assert(byPid[ev.pid], 'no client for pid ' .. tostring(ev.pid))
      local h = assert(target.handlers[ev.event], 'no handler ' .. tostring(ev.event))
      local prev = current
      current = ev.pid
      h(ev.data)
      current = prev
    end
  end
end

local function freshWorld()
  queue, byPid, handlers, clients, sentLog, chats = {}, {}, {}, {}, {}, {}
  current = nil; now = 1000
end

local function worldUp(cs)
  for _, c in ipairs(cs) do c.enter(); c.coop.onWorldReady() end
  for _, c in ipairs(cs) do c.enter(); c.coop.tick(1) end
  flush()
  for _, c in ipairs(cs) do assert(c.coop.active(), 'client not welcomed: ' .. c.name) end
end

local function rehello(c)
  c.enter(); c.coop.reset(); c.coop.onWorldReady(); c.enter(); c.coop.tick(1)
end

local function makeOffer(i)
  return { id = 'job' .. i, from = { n = 'Quarry', g = { 50.1, 14.1 } }, to = { n = 'Site', g = { 50.2, 14.2 } },
    cargoName = 'Gravel' .. i, trailer = 'tipper', km = 40, pay = 4200 + i, haul = { tier = 'semi', kind = 'dryBulk' } }
end

local function publishOffers(c, n)
  c.enter()
  c.S.offers = {}
  for i = 1, n do c.S.offers[i] = makeOffer(i) end
  c.coop.publishOffers()
end

local function firstOpen(c)
  for _, o in ipairs(c.coop.phoneState().offers or {}) do
    if o.state == 'open' then return o end
  end
end

local function findConvoy(c, id)
  for _, cv in ipairs(c.coop.phoneState().convoys or {}) do
    if tostring(cv.convoyId) == tostring(id) then return cv end
  end
end

local function serverConvoy(id)
  for _, cv in ipairs(rt.state.convoys or {}) do
    if tostring(cv.convoyId) == tostring(id) then return cv end
  end
end

local function memberStatus(convoyId, key)
  local cv = serverConvoy(convoyId)
  if not cv then return nil end
  for _, m in ipairs(cv.members) do if m.key == key then return m.status end end
end

local function serverOffer(id)
  for _, o in ipairs(rt.state.offers or {}) do
    if tostring(o.boardId) == tostring(id) then return o end
  end
end

local function disconnect(c)
  rt:onDisconnect(c.pid)
  flush()
end

local function pairInConvoy(cs)
  local alice, bob = cs[1], cs[2]
  publishOffers(alice, 2); flush()
  local o = assert(firstOpen(bob), 'no open offer for bob')
  local id = tostring(o.boardId)
  alice.enter(); assert(alice.coop.take(id) == true); flush()
  assert(alice.S.job and alice.S.job.coop and alice.S.job.coop.convoyId, 'leader job missing convoy')
  local cid = tostring(alice.S.job.coop.convoyId)
  bob.enter()
  local cv = findConvoy(bob, cid)
  assert(cv and cv.canJoin == true and cv.mine == nil)
  assert(bob.coop.joinConvoy(cid) == true); flush()
  assert(bob.S.job and bob.S.job.coop.convoyId == cid and bob.S.job.coop.boardId == nil)
  return id, cid
end

-- 1. Publish / claim race, no double win
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  publishOffers(alice, 2); flush()
  assert(#bob.coop.phoneState().offers == 2)
  local o = assert(firstOpen(bob))
  local id = tostring(o.boardId)
  alice.enter(); assert(alice.coop.take(id) == true)
  bob.enter(); assert(bob.coop.take(id) == true)
  flush()
  assert(#alice.S.orders == 1 and #bob.S.orders == 0, 'exactly one claim wins')
  assert(alice.S.job.coop.boardId == id and alice.S.job.coop.convoyId ~= nil)
  assert(bob.coop.phoneState().notice == 'Job was already taken.')
  local so = assert(serverOffer(id))
  assert(so.state == 'claimed' and so.claimedBy == CE.playerKey('Alice', '10.0.0.1') and #rt.state.offers == 2)
end

-- 2. Convoy join gives both equivalent jobs
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  local id, cid = pairInConvoy({ alice, bob })
  local jobA, jobB = alice.S.job, bob.S.job
  assert(jobA.coop.boardId == id and jobA.coop.convoyId == cid)
  assert(jobB.coop.convoyId == cid and jobB.coop.boardId == nil)
  assert(jobB.id ~= jobA.id and jobA.id == 'job1:coop:' .. id and jobB.id == 'job1:convoy:' .. cid)
  assert(jobB.paymentId == nil and jobB.startedAt == nil)
  assert(jobB.from.g[1] == jobA.from.g[1] and jobB.to.g[2] == jobA.to.g[2] and jobB.pay == jobA.pay and jobB.kind == jobA.kind)
  assert(bob.coop.phoneState().convoys[1].mine == 'joined')
  local cvA = findConvoy(alice, cid)
  assert(#cvA.members == 2 and cvA.members[2].name == 'Bob' and cvA.isLeader == true)
  assert(alice.S.personal.money == 1000 and bob.S.personal.money == 1000)
  for k in pairs(rt.state) do assert(tostring(k):lower():find('money') == nil, 'server state must not carry money') end
  assert(rt.state.convoys[1].leaderJob.pay ~= nil)
  for k in pairs(rt.state.convoys[1]) do assert(tostring(k):lower():find('money') == nil) end
end

-- 3. Both deliver
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  local id, cid = pairInConvoy({ alice, bob })
  local jobA, jobB = alice.S.job, bob.S.job
  alice.enter(); alice.coop.onJobEnded(jobA, 'delivered')
  bob.enter(); bob.coop.onJobEnded(jobB, 'delivered')
  flush()
  assert(#(rt.state.convoys or {}) == 0, 'convoy removed after both delivered')
  assert(serverOffer(id) == nil, 'board entry gone after leader delivered')
  assert(#alice.coop.phoneState().convoys == 0 and #bob.coop.phoneState().convoys == 0)
  local function count(list, name) local n = 0; for _, e in ipairs(list or {}) do if e == name then n = n + 1 end end; return n end
  assert(count(sentLog[2], 'ceCoopBoardClose') == 0 and count(sentLog[2], 'ceCoopConvoyUpdate') == 1)
  assert(count(sentLog[1], 'ceCoopBoardClose') == 1)
end

-- 4. One cancels
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob'); local charlie = newClient(3, 'Charlie')
  worldUp({ alice, bob, charlie })
  local _, cid = pairInConvoy({ alice, bob })
  local jobA, jobB = alice.S.job, bob.S.job
  bob.enter(); bob.coop.onJobEnded(jobB, 'canceled'); flush()
  local cv = assert(serverConvoy(cid))
  assert(cv.joinOpen == true and memberStatus(cid, CE.playerKey('Bob', '10.0.0.2')) == 'canceled')
  assert(memberStatus(cid, CE.playerKey('Alice', '10.0.0.1')) == 'joined')
  local cvC = assert(findConvoy(charlie, cid))
  assert(cvC.canJoin == true and cvC.mine == nil)
  charlie.enter(); assert(charlie.coop.joinConvoy(cid) == true); flush()
  assert(charlie.S.job and charlie.S.job.coop.convoyId == cid)
  assert(#serverConvoy(cid).members == 3)
  assert(#alice.S.orders == 1 and alice.S.job == jobA, 'Bob ending his job does not touch Alice orders')
end

-- 5. Leader cancels
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  local id, cid = pairInConvoy({ alice, bob })
  local jobA, jobB = alice.S.job, bob.S.job
  alice.enter(); alice.coop.onJobEnded(jobA, 'canceled'); flush()
  local cv = assert(serverConvoy(cid))
  assert(cv.joinOpen == false and memberStatus(cid, CE.playerKey('Alice', '10.0.0.1')) == 'canceled')
  local so = assert(serverOffer(id))
  assert(so.state == 'open' and so.claimedBy == nil and so.convoyId == nil)
  local cvB = assert(findConvoy(bob, cid))
  assert(cvB.canJoin == false and cvB.joinOpen == false)
  assert(bob.S.job == jobB)
  bob.enter(); bob.coop.onJobEnded(jobB, 'delivered'); flush()
  assert(#rt.state.convoys == 0 and #alice.coop.phoneState().convoys == 0 and #bob.coop.phoneState().convoys == 0)
  assert(serverOffer(id).state == 'open', 'reopened offer stays on the board')
end

-- 6. Disconnect / reconnect before TTL, expiry after TTL
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  local _, cid = pairInConvoy({ alice, bob })
  local bobKey = CE.playerKey('Bob', '10.0.0.2')
  local jobA, jobB = alice.S.job, bob.S.job
  disconnect(bob)
  assert(memberStatus(cid, bobKey) == 'offline')
  assert(findConvoy(alice, cid).members[2].status == 'offline')
  rehello(bob); flush()
  assert(memberStatus(cid, bobKey) == 'joined' and bob.coop.active())
  assert(findConvoy(bob, cid).mine == 'joined')
  assert(#bob.S.orders == 1 and bob.S.job == jobB, 'reconnect does not duplicate the job')
  disconnect(bob)
  now = now + 1801
  rt:onSweep(); flush()
  assert(memberStatus(cid, bobKey) == 'canceled')
  assert(#rt.state.convoys == 1, 'convoy stays while Alice is still in it')
  rehello(bob); flush()
  assert(bob.S.job == jobB and #bob.S.orders == 1, 'local job still present after offline cancel')
  bob.enter(); bob.coop.onJobEnded(jobB, 'delivered'); flush()
  assert(memberStatus(cid, bobKey) == 'delivered')
  alice.enter(); alice.coop.onJobEnded(jobA, 'delivered'); flush()
  assert(#rt.state.convoys == 0)
end

-- 7. Convoy TTL
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  local _, cid = pairInConvoy({ alice, bob })
  local jobA, jobB = alice.S.job, bob.S.job
  now = now + 7201
  rt:onSweep(); flush()
  assert(#rt.state.convoys == 0)
  assert(#alice.coop.phoneState().convoys == 0 and #bob.coop.phoneState().convoys == 0)
  assert(alice.S.job == jobA and bob.S.job == jobB)
  alice.enter(); alice.coop.onJobEnded(jobA, 'delivered')
  bob.enter(); bob.coop.onJobEnded(jobB, 'delivered'); flush()
  assert(#rt.state.convoys == 0)
end

-- 8. Server restart
do
  freshWorld()
  local fs = memfs()
  rt = newServer(fs)
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  local id, cid = pairInConvoy({ alice, bob })
  local jobA = alice.S.job
  local nOffers, nConvoys = #rt.state.offers, #rt.state.convoys
  rt = newServer(fs)
  assert(#rt.state.offers == nOffers and #rt.state.convoys == nConvoys and nConvoys == 1)
  assert(rt.state.convoys[1].convoyId == cid and rt.state.convoys[1].leaderJob.id == 'job1')
  rehello(alice); rehello(bob); flush()
  assert(alice.coop.active() and bob.coop.active())
  local charlie = newClient(3, 'Charlie')
  charlie.enter(); charlie.coop.onWorldReady(); charlie.enter(); charlie.coop.tick(1); flush()
  assert(charlie.coop.active())
  local cv = assert(findConvoy(charlie, cid))
  assert(cv.canJoin == true)
  charlie.enter(); assert(charlie.coop.joinConvoy(cid) == true); flush()
  assert(charlie.S.job and charlie.S.job.coop.convoyId == cid and charlie.S.job.id == 'job1:convoy:' .. cid)
  assert(#serverConvoy(cid).members == 3)
  now = now + 7201
  rt:onSweep(); flush()
  assert(#rt.state.convoys == 0 and #alice.coop.phoneState().convoys == 0)
end

-- 9. Join with no job / invalid, and equipment mismatch
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  bob.enter(); assert(bob.coop.joinConvoy('nope') == true); flush()
  assert(bob.coop.phoneState().notice == 'Convoy has ended.')
  assert(bob.coop.phoneState().pendingConvoy == false)
  assert(bob.S.job == nil and #bob.S.orders == 0 and #rt.state.convoys == 0)
  publishOffers(alice, 1); flush()
  local o = assert(firstOpen(bob)); local id = tostring(o.boardId)
  alice.enter(); assert(alice.coop.take(id) == true); flush()
  local cid = tostring(alice.S.job.coop.convoyId)
  bob.takeOk = false
  bob.enter(); assert(bob.coop.joinConvoy(cid) == true); flush()
  assert(memberStatus(cid, CE.playerKey('Bob', '10.0.0.2')) == 'canceled')
  assert(bob.S.job == nil and #bob.S.orders == 0)
  assert(bob.coop.phoneState().notice == 'Cannot take this convoy job here (check your vehicle).')
  bob.takeOk = true
end

-- 10. Job finished while away: rejoin reconciles the convoy membership
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice'); local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  local id, cid = pairInConvoy({ alice, bob })
  local bobKey, aliceKey = CE.playerKey('Bob', '10.0.0.2'), CE.playerKey('Alice', '10.0.0.1')
  local jobA, jobB = alice.S.job, bob.S.job
  disconnect(bob)
  assert(memberStatus(cid, bobKey) == 'offline')
  -- Bob finishes his copy in single-player while disconnected
  bob.enter(); bob.coop.onJobEnded(jobB, 'delivered')
  bob.S.job = nil; bob.S.orders = {}
  flush()
  assert(memberStatus(cid, bobKey) == 'offline')
  rehello(bob); flush()
  assert(memberStatus(cid, bobKey) == 'canceled', 'rejoin reports the offline job end')
  assert(#rt.state.convoys == 1 and bob.S.job == nil)
  -- leader side: Alice finishes offline; reconnect closes the stuck claimed offer and the convoy
  disconnect(alice)
  alice.enter(); alice.coop.onJobEnded(jobA, 'delivered'); alice.S.job = nil; alice.S.orders = {}
  flush()
  rehello(alice); flush()
  assert(serverOffer(id) == nil, 'leader reconnect clears the stuck claimed offer')
  assert(#rt.state.convoys == 0, 'convoy closes once the reconciled members are all done')
  assert(alice.coop.phoneState().notice == nil)
end

-- 11. Taxi rides are solo (no convoy), tow jobs are convoyable
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice', 'taxi'); local bob = newClient(2, 'Bob', 'taxi'); local cara = newClient(3, 'Cara', 'trucking')
  worldUp({ alice, bob, cara })
  local taxiJob = { id = 'taxi:address:1>sight:2', kind = 'taxi', cargo = 'passengers', cargoName = '2 passengers',
    taxi = { people = 2, mode = 'rush', fare = { fare = 300 } }, pay = 335,
    from = { id = 'address:1', n = 'Main St 1', g = { 50, 14 } }, to = { id = 'sight:2', n = 'Museum', g = { 50.05, 14.05 } }, km = 4, paymentId = 't1' }
  local towJob = { id = 'tow:1', kind = 'tow', cargoName = 'Tow a broken-down car',
    tow = { class = 'light', cars = { 'covet' }, wrecks = { 'front' } },
    from = { id = 'tow:1', n = 'Roadside', g = { 50, 14 } }, to = { id = 'garage:1', n = 'Workshop', g = { 50.1, 14.1 } }, pay = 300, km = 12, paymentId = 'w1' }
  -- A publishes a taxi ride from taxi mode
  alice.enter(); alice.S.offers = { taxiJob }; alice.coop.publishOffers(); flush()
  local o = assert(firstOpen(bob), 'no taxi offer on the board')
  assert(o.kind == 'taxi' and o.convoyable == false)
  local taxiBoardId = tostring(o.boardId)
  -- B claims it: gets a coop copy, no convoy is created, C has no convoy to join
  local convoysBefore = #rt.state.convoys
  bob.enter(); assert(bob.coop.take(taxiBoardId) == true); flush()
  assert(bob.S.job and bob.S.job.id == taxiJob.id .. ':coop:' .. taxiBoardId and bob.S.job.coop.boardId == taxiBoardId and bob.S.job.coop.convoyId == nil)
  assert(#rt.state.convoys == convoysBefore, 'a taxi claim must not create a convoy')
  assert(serverOffer(taxiBoardId).convoyId == nil, 'a taxi offer carries no convoy id')
  cara.enter()
  assert(#(cara.coop.phoneState().convoys or {}) == 0 and findConvoy(cara, taxiBoardId) == nil)
  -- A switches to trucking and publishes a tow job; B claims it and gets a convoy as leader
  alice.enter(); alice.S.job = nil; alice.S.orders = {}; alice.S.mode = 'trucking'; alice.S.offers = { towJob }; alice.coop.publishOffers(); flush()
  local o2 = assert(firstOpen(bob), 'no tow offer on the board')
  assert(o2.kind == 'tow' and o2.convoyable == true)
  local towBoardId = tostring(o2.boardId)
  bob.enter(); bob.S.job = nil; bob.S.orders = {}; assert(bob.coop.take(towBoardId) == true); flush()
  assert(bob.S.job and bob.S.job.id == towJob.id .. ':coop:' .. towBoardId and bob.S.job.coop.boardId == towBoardId)
  local cid = tostring(bob.S.job.coop.convoyId)
  assert(cid ~= 'nil' and serverConvoy(cid) ~= nil, 'a tow claim opens a convoy')
  assert(serverConvoy(cid).leaderJob.tow.class == 'light')
  -- C joins the tow convoy: own copy, no board id, no payment id, no shared tables
  cara.enter()
  local cv = findConvoy(cara, cid)
  assert(cv and cv.canJoin == true and cv.kind == 'tow')
  assert(cara.coop.joinConvoy(cid) == true); flush()
  local jobC = cara.S.job
  assert(jobC and jobC.id == towJob.id .. ':convoy:' .. cid and jobC.coop.convoyId == cid and jobC.coop.boardId == nil and jobC.paymentId == nil)
  local beforeT = serverConvoy(cid).leaderJob.tow.borrow
  jobC.tow.borrow = true; jobC.pay = 1
  assert(serverConvoy(cid).leaderJob.pay == 300 and serverConvoy(cid).leaderJob.tow.borrow == beforeT, 'joiner mutation must not reach the server convoy')
  assert(alice.S.offers[1].pay == 300 and alice.S.offers[1].tow.borrow == nil, 'joiner mutation must not reach the publisher copy')
  print('coop-loopback scenario11 ok')
end

-- Shared jobs keep one canonical server identity across all crew members.
do
  freshWorld(); rt = newServer()
  local alice = newClient(1, 'Alice')
  local bob = newClient(2, 'Bob')
  worldUp({ alice, bob })
  publishOffers(alice, 1); flush()
  local offer = assert(firstOpen(bob))
  alice.enter()
  assert(alice.coop.takeShared(tostring(offer.boardId)))
  flush()
  local leader = assert(alice.coop.sharedJob())
  assert(leader.jobId and leader.stage == 'accepted' and leader.role == 'driver')
  local phone = alice.coop.phoneState()
  assert(phone.sharedJob and phone.sharedJob.title and phone.sharedJob.stage == 'accepted')
  assert(phone.sharedJob.localRole == 'driver' and phone.sharedJob.nextAction)
  assert(phone.sharedJob.crew[1].name == 'Alice' and phone.sharedJob.crew[1].role == 'driver')
  bob.enter()
  assert(bob.coop.joinSharedJob(leader.jobId))
  flush()
  local crew = assert(bob.coop.sharedJob())
  assert(crew.jobId == leader.jobId and crew.role == 'crew' and #crew.members == 2)
  assert(alice.coop.sharedJob().jobId == crew.jobId and #alice.coop.sharedJob().members == 2)
  local rev = crew.rev
  alice.enter(); assert(alice.coop.sharedTransition(crew.jobId, 'at_pickup')); flush()
  assert(alice.coop.sharedJob().stage == 'at_pickup' and alice.coop.sharedJob().rev == rev + 1)
  assert(bob.coop.sharedJob().stage == 'at_pickup' and bob.coop.sharedJob().rev == rev + 1)
  disconnect(bob)
  assert(rt.state.sharedJobs[1].members[2].status == 'offline')
  rehello(bob); flush()
  assert(bob.coop.sharedJob().jobId == leader.jobId and bob.coop.sharedJob().role == 'crew')
  local currentRev = bob.coop.sharedJob().rev
  alice.enter(); assert(alice.coop.sharedTransition(leader.jobId, 'loaded')); flush()
  assert(bob.coop.sharedJob().stage == 'loaded' and bob.coop.sharedJob().rev == currentRev + 1)
  alice.enter(); assert(alice.coop.sharedTransition(leader.jobId, 'at_delivery')); flush()
  alice.enter(); assert(alice.coop.sharedTransition(leader.jobId, 'delivered', 101)); flush()
  local aliceGrants, bobGrants = alice.coop.pendingSharedGrants(), bob.coop.pendingSharedGrants()
  assert(#aliceGrants == 1 and aliceGrants[1].amount == 51)
  assert(#bobGrants == 1 and bobGrants[1].amount == 50)
  alice.enter(); assert(alice.coop.ackSharedGrant(aliceGrants[1].grantId)); flush()
  assert(#alice.coop.pendingSharedGrants() == 0 and #bob.coop.pendingSharedGrants() == 1)
  assert(#rt.state.sharedJobs == 1 and rt.state.sharedJobs[1].jobId == leader.jobId)
end
print('coop-loopback shared-job scenario ok')

-- Marketplace relays the transfer only to the buyer and persists metadata, never the car payload.
do
  freshWorld(); rt = newServer()
  local seller = newClient(1, 'Seller'); local buyer = newClient(2, 'Buyer')
  worldUp({ seller, buyer })
  seller.enter()
  TriggerServerEvent('ceCoopMarketPublish', encode({ model = 'pigeon', name = 'Pigeon', price = 1200,
    km = 12, condition = 0.9 }))
  flush()
  local listing = assert(rt.state.marketListings[1])
  buyer.enter()
  TriggerServerEvent('ceCoopMarketReserve', encode({ listingId = listing.listingId, listingRev = listing.rev, txId = 'market_tx_loop' }))
  flush()
  seller.enter()
  TriggerServerEvent('ceCoopMarketSellerConfirm', encode({ txId = 'market_tx_loop', listingRev = listing.rev,
    car = { model = 'pigeon', config = { private = true }, physicalDamage = { private = true } } }))
  flush()
  assert(buyer.handlers.ceCoopMarketTransfer, 'confirmed transfer is delivered to buyer')
  local transfer = buyer.coop.marketState().transfer
  assert(transfer and transfer.txId == 'market_tx_loop' and transfer.car.model == 'pigeon')
  assert(transfer.car.physicalDamage == nil, 'local damage is not relayed')
  assert(buyer.marketImports.market_tx_loop == 1 and rt.state.marketTransactions[1].status == 'committed',
    'buyer imports before requesting and completing server commit')
  assert(rt.state.marketTransactions[1].car == nil, 'vehicle payload is not persisted on server')
end
print('coop-loopback marketplace transfer relay ok')
print('coop-loopback ok')
