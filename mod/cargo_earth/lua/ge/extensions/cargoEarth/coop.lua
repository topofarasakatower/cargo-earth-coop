-- Cargo Earth Co-op: client session for the shared dispatch board (BeamMP + BeamNG.Earth).
-- Strict no-op when BeamMP is absent or the server plugin does not answer.
local P = require('cargoEarth/coop_protocol')
local coop = { VERSION = '0.15.0-coop.3', PROTO = 1 }

local core, S, deps
local available = false
local welcomed = false
local refused = false
local refusedReason = nil
local wantHello = false
local handlersAdded = false
local nextHelloAt = 0
local helloSentAt = nil
local serverId = nil
local playerKey = nil
local rev = -1
local board = {}
local online = {}
local cfg = {}
local marketListings, marketTransactions, lastMarketResult, marketTransfer, marketRecoverySent = {}, {}, nil, nil, {}
local pendingBoardId = nil
local pendingAt = nil
local pendingConvoyId = nil
local pendingConvoyAt = nil
local convoys = {}
local shared = nil
local sharedGrants = {}
local appliedSharedGrantIds = {}
local pendingSharedBoardId = nil
local pendingSharedJobId = nil
local pendingSharedAt = nil
local notice = nil
local noticeAt = nil
local nextPublishAt = 0
local closed = {}
local clock = 0

local function send(event, payload)
  local trig, enc = rawget(_G, 'TriggerServerEvent'), rawget(_G, 'jsonEncode')
  if not trig or not enc then return false end
  local ok, text = pcall(enc, payload)
  if not ok or type(text) ~= 'string' then return false end
  local sent = pcall(trig, event, text)
  return sent
end

local function decode(data)
  local dec = rawget(_G, 'jsonDecode')
  if type(dec) ~= 'function' then return nil end
  local ok, m = pcall(dec, data)
  if ok and type(m) == 'table' then return m end
  return nil
end

local function reconcile()
  if not S or type(S.orders) ~= 'table' then return end
  for _, order in ipairs(S.orders) do
    local job = type(order) == 'table' and order.job
    local c = type(job) == 'table' and job.coop
    if type(c) == 'table' and c.boardId ~= nil then
      local id = tostring(c.boardId)
      local found = false
      for _, o in ipairs(board) do
        if type(o) == 'table' and tostring(o.boardId) == id then found = true break end
      end
      if found then c.expired = nil else c.expired = true end
    end
  end
end

local function hasLocalConvoy(cid)
  if not S or type(S.orders) ~= 'table' then return false end
  for _, order in ipairs(S.orders) do
    local job = type(order) == 'table' and order.job
    local c = type(job) == 'table' and job.coop
    if type(c) == 'table' and c.convoyId ~= nil and tostring(c.convoyId) == cid then return true end
  end
  return false
end

local function localSharedJob(jobId)
  if type(S) ~= 'table' then return nil end
  for _, order in ipairs(type(S.orders) == 'table' and S.orders or {}) do
    local job = type(order) == 'table' and order.job
    if type(job) == 'table' and type(job.coop) == 'table'
      and tostring(job.coop.sharedJobId or '') == tostring(jobId) then return job end
  end
  if type(S.job) == 'table' and type(S.job.coop) == 'table'
    and tostring(S.job.coop.sharedJobId or '') == tostring(jobId) then return S.job end
  return nil
end

local function applySharedSnapshot(view)
  if type(view) ~= 'table' then shared = nil; return true end
  if shared and tostring(shared.jobId) == tostring(view.jobId) and (tonumber(view.rev) or -1) < (tonumber(shared.rev) or -1) then
    return true
  end
  local job = P.sharedJobCopy(view.jobId, view, playerKey)
  if not job then return false end
  shared = view
  local localJob = localSharedJob(view.jobId)
  if localJob then
    localJob.coop.role, localJob.coop.stage, localJob.coop.rev = job.coop.role, job.coop.stage, job.coop.rev
  elseif view.status == 'active' and core and type(core.takeJob) == 'function' then
    local ok, taken = pcall(core.takeJob, job)
    if not ok or taken ~= true then
      notice, noticeAt = 'Cannot take this shared job here (check your vehicle).', clock
      send('ceCoopSharedTransition', { jobId = view.jobId, expectedRev = view.rev, action = 'failed' })
      return false
    end
  end
  return true
end

local function onSharedJob(m)
  if not welcomed then return end
  if not applySharedSnapshot(m.job) then
    notice, noticeAt = 'Invalid shared job from server.', clock
  end
  pendingSharedBoardId, pendingSharedJobId, pendingSharedAt = nil, nil, nil
end

local function onSharedGrant(m)
  if not welcomed or type(m) ~= 'table' or type(m.grantId) ~= 'string' then return end
  if appliedSharedGrantIds[m.grantId] then
    send('ceCoopSharedGrantAck', { grantId = m.grantId })
    return
  end
  if sharedGrants[m.grantId] then return end
  local grant = {
    jobId = m.jobId, grantId = m.grantId, amount = tonumber(m.amount) or 0,
    title = tostring(m.title or ''), outcome = m.outcome,
  }
  sharedGrants[m.grantId] = grant
  if not core or type(core.applySharedGrant) ~= 'function' then return end
  local ok, applied = pcall(core.applySharedGrant, grant)
  local alreadySettled = false
  if not ok or applied ~= true then
    local state = type(core.state) == 'function' and core.state() or nil
    local settled = state and state.career and state.career.accounts and state.career.accounts.settled
    alreadySettled = type(settled) == 'table' and settled[m.grantId] == true
    if not alreadySettled then return end
  end
  appliedSharedGrantIds[m.grantId] = true
  coop.ackSharedGrant(m.grantId)
end

local function onSharedError(m)
  pendingSharedBoardId, pendingSharedJobId, pendingSharedAt = nil, nil, nil
  notice = 'Shared job request failed (' .. tostring(m.err or 'server') .. ').'
  noticeAt = clock
end

local function onWelcome(m)
  if m.proto ~= coop.PROTO then
    refused, welcomed, refusedReason = true, false, 'version'
    return
  end
  welcomed, refused, refusedReason = true, false, nil
  available = true
  if serverId ~= nil and m.serverId ~= serverId then closed = {} end
  serverId = m.serverId
  playerKey = m.playerKey
  if type(m.rev) == 'number' then rev = m.rev end
  board = type(m.board) == 'table' and m.board or {}
  convoys = type(m.convoys) == 'table' and m.convoys or {}
  online = type(m.online) == 'table' and m.online or {}
  cfg = type(m.config) == 'table' and m.config or {}
  notice, noticeAt = nil, nil
  applySharedSnapshot(m.sharedJob)
  reconcile()
  -- a convoy job that ended while away from the server is reported on rejoin
  for _, cv in ipairs(convoys) do
    if type(cv) == 'table' and cv.convoyId ~= nil then
      local cid = tostring(cv.convoyId)
      local mine
      for _, mm in ipairs(type(cv.members) == 'table' and cv.members or {}) do
        if type(mm) == 'table' and mm.key == playerKey then mine = mm.status end
      end
      if (mine == 'joined' or mine == 'offline') and not hasLocalConvoy(cid) then
        if cv.leaderKey == playerKey and cv.boardId ~= nil then
          local bid = tostring(cv.boardId)
          if not closed['b:' .. bid] then
            closed['b:' .. bid] = true
            send('ceCoopBoardClose', { boardId = bid, outcome = 'failed' })
          end
        elseif not closed['v:' .. cid] then
          closed['v:' .. cid] = true
          send('ceCoopConvoyUpdate', { convoyId = cid, status = 'canceled' })
        end
      end
    end
  end
end

local function onRefused(m)
  refused, welcomed, refusedReason = true, false, tostring(m.reason or 'version')
  pendingBoardId, pendingAt = nil, nil
end

local function onBoard(m)
  if not welcomed then return end
  if type(m.rev) == 'number' and m.rev >= rev then
    rev = m.rev
    board = type(m.board) == 'table' and m.board or {}
    convoys = type(m.convoys) == 'table' and m.convoys or {}
    online = type(m.online) == 'table' and m.online or {}
  end
end

local function onClaimResult(m)
  local id = tostring(m.boardId or '')
  if pendingBoardId == nil or id ~= tostring(pendingBoardId) then return end
  pendingBoardId, pendingAt = nil, nil
  if m.ok and type(m.job) == 'table' then
    local job = P.claimJob(id, m.job, m.convoyId)
    if not job then
      notice, noticeAt = 'Invalid job from server.', clock
      return
    end
    local okTake = false
    if core and type(core.takeJob) == 'function' then
      local ok, res = pcall(core.takeJob, job)
      okTake = ok and res == true
    end
    if okTake then
      closed['b:' .. id] = nil
      notice, noticeAt = nil, nil
    else
      closed['b:' .. id] = true
      send('ceCoopBoardClose', { boardId = id, outcome = 'failed' })
      notice, noticeAt = 'Cannot take this job here (check your vehicle).', clock
    end
  else
    local err = m.err
    if err == 'taken' then notice = 'Job was already taken.'
    elseif err == 'gone' then notice = 'Job is no longer available.'
    elseif err == 'expired' then notice = 'Job expired.'
    elseif err == 'bad_request' then notice = 'Bad request.'
    else notice = 'Server refused the job.' end
    noticeAt = clock
  end
end

local function onConvoyJob(m)
  local id = tostring(m.convoyId or '')
  if pendingConvoyId == nil or id ~= tostring(pendingConvoyId) then return end
  pendingConvoyId, pendingConvoyAt = nil, nil
  if m.ok ~= false and type(m.job) == 'table' then
    local job = P.joinJob(id, m.job)
    if not job then
      closed['v:' .. id] = true
      send('ceCoopConvoyUpdate', { convoyId = id, status = 'canceled' })
      notice, noticeAt = 'Invalid convoy job from server.', clock
      return
    end
    local okTake = false
    if core and type(core.takeJob) == 'function' then
      local ok, res = pcall(core.takeJob, job)
      okTake = ok and res == true
    end
    if okTake then
      closed['v:' .. id] = nil
      notice, noticeAt = nil, nil
    else
      send('ceCoopConvoyUpdate', { convoyId = id, status = 'canceled' })
      notice, noticeAt = 'Cannot take this convoy job here (check your vehicle).', clock
    end
  else
    local err = m.err
    if err == 'full' then notice = 'Convoy is full.'
    elseif err == 'closed' then notice = 'Convoy is no longer open.'
    elseif err == 'gone' then notice = 'Convoy has ended.'
    elseif err == 'expired' then notice = 'Convoy expired.'
    elseif err == 'bad_request' then notice = 'Bad request.'
    else notice = 'Server refused the convoy job.' end
    noticeAt = clock
  end
end

local function onBoardError(m)
  if m.err == 'too_large' then notice = 'Offers are too large to publish.'
  else notice = 'Server refused the offers (' .. tostring(m.err) .. ').' end
  noticeAt = clock
end

local function onMarketState(m)
  marketListings, marketTransactions = {}, {}
  if type(m.listings) == 'table' then
    for i, item in ipairs(m.listings) do
      if i > 500 then break end
      local summary = type(item) == 'table' and P.marketListing(item.summary)
      if summary and type(item.listingId) == 'string' and type(item.ownerKey) == 'string'
        and type(item.ownerName) == 'string' and type(item.rev) == 'number'
        and (item.state == 'open' or item.state == 'reserved' or item.state == 'sold' or item.state == 'withdrawn')
        and type(item.expiresAt) == 'number' then
        marketListings[#marketListings + 1] = { listingId = item.listingId, rev = item.rev, ownerKey = item.ownerKey,
          ownerName = item.ownerName, summary = summary, state = item.state, expiresAt = item.expiresAt,
          pending = item.state == 'reserved' }
      end
    end
  end
  if type(m.transactions) == 'table' then
    for i, tx in ipairs(m.transactions) do
      if i > 100 then break end
      if type(tx) == 'table' and type(tx.txId) == 'string' and type(tx.listingId) == 'string'
        and (tx.status == 'reserved' or tx.status == 'confirmed' or tx.status == 'committed' or tx.status == 'aborted') then
        local receipt = { txId = tx.txId, listingId = tx.listingId, status = tx.status,
          buyer = tx.buyer == true, seller = tx.seller == true, amount = tx.amount }
        marketTransactions[#marketTransactions + 1] = receipt
        if welcomed and receipt.status == 'committed' and type(core) == 'table'
          and type(core.coopMarketSettle) == 'function' and type(receipt.amount) == 'number' then
          local role = receipt.buyer and 'buyer' or (receipt.seller and 'seller' or nil)
          if role then
            local ok, settled = pcall(core.coopMarketSettle, receipt.txId, role, receipt.amount)
            if ok and settled then send('ceCoopMarketReceiptAck', { txId = receipt.txId }) end
          end
        elseif welcomed and receipt.status == 'confirmed' and receipt.seller and not marketRecoverySent[receipt.txId] then
          for _, listing in ipairs(marketListings) do
            if listing.listingId == receipt.listingId and listing.state == 'reserved'
              and coop.confirmMarketSeller(receipt.txId, listing.rev) then
              marketRecoverySent[receipt.txId] = true
              break
            end
          end
        end
      end
    end
  end
end

local function onMarketResult(m)
  local actions = { publish = true, withdraw = true, reserve = true, sellerConfirm = true,
    commit = true, abort = true, ack = true }
  if not actions[m.action] then return end
  lastMarketResult = {
    action = m.action,
    result = type(m.result) == 'table' and P.sanitize(m.result) or m.result == true,
    err = type(m.err) == 'string' and m.err:sub(1, 64) or nil,
  }
end

local function onMarketTransfer(m)
  if not welcomed or type(m.txId) ~= 'string' or #m.txId > 80 or not m.txId:match('^[%w:_%-]+$')
    or type(m.car) ~= 'table' or type(core) ~= 'table' or type(core.coopMarketImportCar) ~= 'function' then return end
  local car = {}
  for _, key in ipairs({ 'model', 'key', 'name', 'kind', 'km', 'condition', 'paid', 'config', 'parts', 'faults' }) do
    if m.car[key] ~= nil then car[key] = P.sanitize(m.car[key]) end
  end
  local ok, imported, receipt = pcall(core.coopMarketImportCar, car, m.txId)
  marketTransfer = { txId = m.txId, car = car, imported = ok and imported == true,
    receipt = ok and imported == true and P.sanitize(receipt) or nil, err = ok and imported ~= true and tostring(receipt or 'import_failed') or nil }
  if marketTransfer.imported then coop.commitMarket(m.txId) end
end

local function ensureHandlers()
  if handlersAdded then return end
  local add = rawget(_G, 'AddEventHandler')
  if type(add) ~= 'function' then return end
  local ok = pcall(function()
    add('ceCoopWelcome', function(data) local m = decode(data); if m then onWelcome(m) end end, 'cargoEarthCoop')
    add('ceCoopRefused', function(data) local m = decode(data); if m then onRefused(m) end end, 'cargoEarthCoop')
    add('ceCoopBoard', function(data) local m = decode(data); if m then onBoard(m) end end, 'cargoEarthCoop')
    add('ceCoopClaimResult', function(data) local m = decode(data); if m then onClaimResult(m) end end, 'cargoEarthCoop')
    add('ceCoopBoardError', function(data) local m = decode(data); if m then onBoardError(m) end end, 'cargoEarthCoop')
    add('ceCoopConvoyJob', function(data) local m = decode(data); if m then onConvoyJob(m) end end, 'cargoEarthCoop')
    add('ceCoopSharedJob', function(data) local m = decode(data); if m then onSharedJob(m) end end, 'cargoEarthCoop')
    add('ceCoopSharedError', function(data) local m = decode(data); if m then onSharedError(m) end end, 'cargoEarthCoop')
    add('ceCoopSharedGrant', function(data) local m = decode(data); if m then onSharedGrant(m) end end, 'cargoEarthCoop')
    add('ceCoopMarketState', function(data) local m = decode(data); if m then onMarketState(m) end end, 'cargoEarthCoop')
    add('ceCoopMarketResult', function(data) local m = decode(data); if m then onMarketResult(m) end end, 'cargoEarthCoop')
    add('ceCoopMarketTransfer', function(data) local m = decode(data); if m then onMarketTransfer(m) end end, 'cargoEarthCoop')
    for _, event in ipairs({'ceCoopTrafficRole', 'ceCoopTrafficFrame'}) do
      add(event, function(data)
        if type(data) ~= 'string' or #data > 98304 then return end
        local m = decode(data)
        if m and core and core.environment then core.environment.receiveTraffic(event, m) end
      end, 'cargoEarthCoop')
    end
  end)
  if ok then handlersAdded = true end
end

local function dropSession()
  welcomed, refused = false, false
  pendingBoardId, pendingAt = nil, nil
  pendingConvoyId, pendingConvoyAt = nil, nil
  pendingSharedBoardId, pendingSharedJobId = nil, nil
  board, convoys, online = {}, {}, {}
  marketListings, marketTransactions, lastMarketResult, marketTransfer, marketRecoverySent = {}, {}, nil, nil, {}
  shared, sharedGrants = nil, {}
  rev = -1
  nextHelloAt = 0
  helloSentAt = nil
end

function coop.available()
  return rawget(_G, 'TriggerServerEvent') ~= nil and rawget(_G, 'AddEventHandler') ~= nil
end

function coop.active() return welcomed == true end
function coop.trafficConnection()
  if welcomed and coop.available() and cfg.trafficSync == 1 and type(cfg.trafficToken) == 'string' then
    return {token = cfg.trafficToken}
  end
end
function coop.trafficSend(event, payload)
  if not coop.trafficConnection() or (event ~= 'ceCoopTrafficJoin' and event ~= 'ceCoopTrafficFrame') then return false end
  return send(event, payload)
end

function coop.setup(c, s, d)
  core, S, deps = c, s, d or {}
end

function coop.onWorldReady()
  wantHello = true
  nextHelloAt = 0
end

function coop.reset()
  welcomed, refused, refusedReason = false, false, nil
  wantHello = false
  board, convoys, online, cfg = {}, {}, {}, {}
  marketListings, marketTransactions, lastMarketResult, marketTransfer, marketRecoverySent = {}, {}, nil, nil, {}
  rev = -1
  pendingBoardId, pendingAt = nil, nil
  pendingConvoyId, pendingConvoyAt = nil, nil
  pendingSharedBoardId, pendingSharedJobId = nil, nil
  shared, sharedGrants = nil, {}
  notice, noticeAt = nil, nil
  nextHelloAt, helloSentAt = 0, nil
  nextPublishAt = 0
  closed = {}
  serverId, playerKey = nil, nil
end

function coop.tick(dt)
  clock = clock + (dt or 0)
  if not coop.available() then
    if available or welcomed then dropSession() end
    available = false
    return
  end
  available = true
  ensureHandlers()
  if welcomed or refused then
    if pendingBoardId ~= nil and (clock - (pendingAt or 0)) > 10 then
      pendingBoardId, pendingAt = nil, nil
      notice, noticeAt = 'No answer from server.', clock
    end
    if pendingConvoyId ~= nil and (clock - (pendingConvoyAt or 0)) > 10 then
      pendingConvoyId, pendingConvoyAt = nil, nil
      notice, noticeAt = 'No answer from server.', clock
    end
    if (pendingSharedBoardId ~= nil or pendingSharedJobId ~= nil) and clock - (pendingSharedAt or 0) > 10 then
      pendingSharedBoardId, pendingSharedJobId, pendingSharedAt = nil, nil, nil
      notice, noticeAt = 'No answer from server.', clock
    end
    return
  end
  if wantHello and clock >= nextHelloAt then
    helloSentAt = clock
    nextHelloAt = clock + 10
    send('ceCoopHello', { proto = coop.PROTO, addon = coop.VERSION })
  end
end

function coop.publishOffers()
  if not welcomed or not core or not S then return end
  local descs = {}
  local mode = S.mode
  if (mode == 'courier' or mode == 'trucking' or mode == 'taxi') and type(S.offers) == 'table' then
    for _, j in ipairs(S.offers) do
      local d = P.descriptor(mode, j)
      if d then descs[#descs + 1] = d end
    end
  end
  send('ceCoopBoardPublish', { offers = descs })
end

function coop.phoneTick()
  if not welcomed or not S or not core then return end
  if S.job then return end
  if deps and type(deps.inOwnCar) == 'function' and not deps.inOwnCar() then return end
  if clock < nextPublishAt then return end
  nextPublishAt = clock + 20
  if type(core.generate) == 'function' then pcall(core.generate) end
  coop.publishOffers()
end

function coop.take(boardId)
  if not welcomed or pendingBoardId ~= nil or pendingConvoyId ~= nil then return false end
  local id = tostring(boardId or '')
  if id == '' then return false end
  pendingBoardId, pendingAt = id, clock
  notice, noticeAt = nil, nil
  if not send('ceCoopBoardClaim', { boardId = id }) then
    pendingBoardId, pendingAt = nil, nil
    return false
  end
  return true
end

function coop.takeShared(boardId)
  if not welcomed or pendingSharedBoardId ~= nil or pendingSharedJobId ~= nil
    or pendingBoardId ~= nil or pendingConvoyId ~= nil then return false end
  local id = tostring(boardId or '')
  if id == '' then return false end
  pendingSharedBoardId, pendingSharedAt = id, clock
  if not send('ceCoopSharedJoin', { boardId = id }) then
    pendingSharedBoardId, pendingSharedAt = nil, nil
    return false
  end
  return true
end

function coop.joinSharedJob(jobId)
  if not welcomed or (S and S.job) or pendingSharedBoardId ~= nil or pendingSharedJobId ~= nil
    or pendingBoardId ~= nil or pendingConvoyId ~= nil then return false end
  local id = tostring(jobId or '')
  if id == '' then return false end
  pendingSharedJobId, pendingSharedAt = id, clock
  if not send('ceCoopSharedJoin', { jobId = id }) then
    pendingSharedJobId, pendingSharedAt = nil, nil
    return false
  end
  return true
end

function coop.sharedTransition(jobId, action, totalPay)
  if not welcomed or type(shared) ~= 'table' or tostring(shared.jobId) ~= tostring(jobId or '') then return false end
  return send('ceCoopSharedTransition', {
    jobId = shared.jobId, expectedRev = shared.rev, action = action, totalPay = totalPay,
  })
end

function coop.sharedJob() return shared end

function coop.pendingSharedGrants()
  local out = {}
  for _, grant in pairs(sharedGrants) do out[#out + 1] = grant end
  table.sort(out, function(a, b) return a.grantId < b.grantId end)
  return out
end

function coop.ackSharedGrant(grantId)
  local id = tostring(grantId or '')
  if not welcomed or not sharedGrants[id] then return false end
  if not send('ceCoopSharedGrantAck', { grantId = id }) then return false end
  sharedGrants[id] = nil
  return true
end

function coop.joinConvoy(convoyId)
  if not welcomed or pendingBoardId ~= nil or pendingConvoyId ~= nil then return false end
  if S and S.job then
    notice, noticeAt = 'Finish your active job first.', clock
    return false
  end
  local id = tostring(convoyId or '')
  if id == '' then return false end
  pendingConvoyId, pendingConvoyAt = id, clock
  notice, noticeAt = nil, nil
  if not send('ceCoopConvoyJoin', { convoyId = id }) then
    pendingConvoyId, pendingConvoyAt = nil, nil
    return false
  end
  return true
end

function coop.onJobEnded(job, outcome)
  if not welcomed or type(job) ~= 'table' then return end
  local c = job.coop
  if type(c) ~= 'table' then return end
  if c.sharedJobId ~= nil then
    local id = tostring(c.sharedJobId)
    local key = 's:' .. id .. ':' .. tostring(outcome)
    if closed[key] then return end
    closed[key] = true
    coop.sharedTransition(id, outcome, c.totalPay)
  elseif c.boardId ~= nil then
    local id = tostring(c.boardId)
    local key = 'b:' .. id
    if closed[key] then return end
    closed[key] = true
    local oc = outcome
    if oc ~= 'delivered' and oc ~= 'canceled' and oc ~= 'failed' then oc = 'failed' end
    send('ceCoopBoardClose', { boardId = id, outcome = oc })
  elseif c.convoyId ~= nil then
    local id = tostring(c.convoyId)
    local key = 'v:' .. id
    if closed[key] then return end
    closed[key] = true
    send('ceCoopConvoyUpdate', { convoyId = id, status = outcome == 'delivered' and 'delivered' or 'canceled' })
  end
end

function coop.phoneState()
  if not available then return nil end
  local status = 'unavailable'
  if welcomed then status = 'active' elseif refused then status = 'outdated' end
  local offers = {}
  for _, o in ipairs(board) do
    if type(o) == 'table' then
      offers[#offers + 1] = {
        boardId = o.boardId, kind = o.kind, convoyable = o.convoyable == true,
        summary = o.summary, publisher = o.publishedByName, mine = (o.publishedBy == playerKey),
        state = o.state, takenByName = o.claimedByName, takenByMe = (o.claimedBy == playerKey),
        pending = (pendingBoardId ~= nil and tostring(o.boardId) == tostring(pendingBoardId)),
      }
    end
  end
  local names = {}
  for _, p in ipairs(online) do
    if type(p) == 'table' then names[#names + 1] = { name = p.name, key = p.key } end
  end
  local maxSize = tonumber(cfg.maxConvoySize) or 4
  local outConvoys = {}
  for _, cv in ipairs(convoys) do
    if type(cv) == 'table' and cv.convoyId ~= nil then
      local cid = tostring(cv.convoyId)
      local list = type(cv.members) == 'table' and cv.members or {}
      local members, mine = {}, nil
      for _, mm in ipairs(list) do
        if type(mm) == 'table' then
          local isMine = (mm.key == playerKey)
          if isMine then mine = mm.status end
          members[#members + 1] = { name = mm.name, key = mm.key, status = mm.status, mine = isMine }
        end
      end
      local full = #list >= maxSize
      local pend = (pendingConvoyId ~= nil and tostring(pendingConvoyId) == cid)
      outConvoys[#outConvoys + 1] = {
        convoyId = cv.convoyId, kind = cv.kind, summary = cv.summary, leader = cv.leaderName, leaderKey = cv.leaderKey,
        isLeader = (cv.leaderKey == playerKey), joinOpen = cv.joinOpen == true, full = full, members = members, mine = mine,
        pending = pend,
        canJoin = (mine == nil and cv.joinOpen == true and not full and not (S and S.job)
          and pendingConvoyId == nil and pendingBoardId == nil),
      }
    end
  end
  if notice ~= nil and noticeAt ~= nil and (clock - noticeAt) > 6 then
    notice, noticeAt = nil, nil
  end
  local sharedPhone
  if type(shared) == 'table' then
    local stageLabels = {
      accepted = 'Accepted', at_pickup = 'At pickup', loaded = 'Loaded',
      at_delivery = 'At delivery', terminal = 'Finished',
    }
    local nextActions = {
      accepted = 'Travel to pickup',
      at_pickup = 'Load the cargo',
      loaded = 'Travel to delivery',
      at_delivery = 'Complete delivery',
    }
    local crew = {}
    for _, member in ipairs(type(shared.members) == 'table' and shared.members or {}) do
      if type(member) == 'table' then
        crew[#crew + 1] = {
          key = tostring(member.key or member.name or #crew + 1),
          name = tostring(member.name or 'Player'),
          role = tostring(member.role or 'crew'),
          status = tostring(member.status or 'unknown'),
          mine = member.mine == true,
        }
      end
    end
    sharedPhone = {
      jobId = tostring(shared.jobId or ''),
      title = tostring(shared.summary and shared.summary.title or 'Shared job'),
      stage = tostring(shared.stage or ''),
      stageLabel = stageLabels[shared.stage] or (shared.status == 'terminal' and 'Finished' or 'In progress'),
      rev = tonumber(shared.rev) or 0,
      crew = crew,
      nextAction = nextActions[shared.stage] or (shared.status == 'terminal' and 'Job finished' or 'Continue the job'),
      localRole = tostring(shared.role or 'crew'),
      status = tostring(shared.status or 'active'),
      outcome = shared.outcome and tostring(shared.outcome) or nil,
    }
  end
  return { status = status, notice = notice, online = names, offers = offers, convoys = outConvoys,
    sharedJob = sharedPhone, sharedGrants = coop.pendingSharedGrants(),
    pending = pendingBoardId ~= nil, pendingConvoy = pendingConvoyId ~= nil,
    pendingShared = pendingSharedBoardId ~= nil or pendingSharedJobId ~= nil,
    market = coop.marketState(), serverId = serverId }
end

function coop.marketState()
  local listings = P.sanitize(marketListings)
  for _, listing in ipairs(listings) do
    if core and core.G and type(core.G.carInfo) == 'function' then
      local ok, info = pcall(core.G.carInfo, listing.summary.model, '')
      if ok and type(info) == 'table' and type(info.preview) == 'string' then
        listing.info = { preview = info.preview }
      end
    end
  end
  return { listings = listings, transactions = P.sanitize(marketTransactions),
    result = P.sanitize(lastMarketResult), transfer = P.sanitize(marketTransfer) }
end

function coop.publishMarket(fleetId, price)
  if not welcomed or not core or type(core.coopMarketExportCar) ~= 'function' then return false end
  local ok, car = pcall(core.coopMarketExportCar, fleetId)
  if not ok or type(car) ~= 'table' then return false end
  local summary = P.marketListing({ model = car.model, name = car.name, price = price, km = car.km,
    condition = car.condition, specs = car.specs, defects = car.defects })
  return summary ~= nil and send('ceCoopMarketPublish', summary) or false
end

function coop.withdrawMarket(listingId)
  local id = tostring(listingId or '')
  if not welcomed or id == '' then return false end
  return send('ceCoopMarketWithdraw', { listingId = id })
end

function coop.reserveMarket(listingId, listingRev, txId)
  local id, tx = tostring(listingId or ''), tostring(txId or '')
  if not welcomed or id == '' or type(listingRev) ~= 'number' or tx == '' or #tx > 80
    or not tx:match('^[%w:_%-]+$') then return false end
  for _, listing in ipairs(marketListings) do
    if listing.listingId == id and listing.rev == listingRev and listing.state == 'open' then
      return send('ceCoopMarketReserve', { listingId = id, listingRev = listingRev, txId = tx })
    end
  end
  return false
end

function coop.confirmMarketSeller(txId, listingRev, fleetId)
  local tx = tostring(txId or '')
  if not welcomed or tx == '' or #tx > 80 or not tx:match('^[%w:_%-]+$')
    or type(core) ~= 'table' or type(core.coopMarketExportCar) ~= 'function' then return false end
  local ok, car = pcall(core.coopMarketExportCar, fleetId, tx)
  if not ok or type(car) ~= 'table' then return false end
  local transfer = {}
  for _, key in ipairs({ 'model', 'key', 'name', 'kind', 'km', 'condition', 'paid', 'config', 'parts', 'faults' }) do
    if car[key] ~= nil then transfer[key] = P.sanitize(car[key]) end
  end
  return send('ceCoopMarketSellerConfirm', { txId = tx, listingRev = listingRev, car = transfer })
end

function coop.commitMarket(txId)
  local tx = tostring(txId or '')
  if not welcomed or tx == '' or #tx > 80 or not tx:match('^[%w:_%-]+$') then return false end
  return send('ceCoopMarketCommit', { txId = tx })
end

function coop.abortMarket(txId)
  local tx = tostring(txId or '')
  if not welcomed or tx == '' or #tx > 80 or not tx:match('^[%w:_%-]+$') then return false end
  return send('ceCoopMarketAbort', { txId = tx })
end

return coop
