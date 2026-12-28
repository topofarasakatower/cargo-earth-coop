-- Cargo Earth Co-op: client session for the shared dispatch board (BeamMP + BeamNG.Earth).
-- Strict no-op when BeamMP is absent or the server plugin does not answer.
local P = require('cargoEarth/coop_protocol')
local coop = { VERSION = '0.15.0-coop.1', PROTO = 1 }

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
local pendingBoardId = nil
local pendingAt = nil
local pendingConvoyId = nil
local pendingConvoyAt = nil
local convoys = {}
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
  end)
  if ok then handlersAdded = true end
end

local function dropSession()
  welcomed, refused = false, false
  pendingBoardId, pendingAt = nil, nil
  pendingConvoyId, pendingConvoyAt = nil, nil
  board, convoys, online = {}, {}, {}
  rev = -1
  nextHelloAt = 0
  helloSentAt = nil
end

function coop.available()
  return rawget(_G, 'TriggerServerEvent') ~= nil and rawget(_G, 'AddEventHandler') ~= nil
end

function coop.active() return welcomed == true end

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
  rev = -1
  pendingBoardId, pendingAt = nil, nil
  pendingConvoyId, pendingConvoyAt = nil, nil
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
  if c.boardId ~= nil then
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
  return { status = status, notice = notice, online = names, offers = offers, convoys = outConvoys,
    pending = pendingBoardId ~= nil, pendingConvoy = pendingConvoyId ~= nil, serverId = serverId }
end

return coop
