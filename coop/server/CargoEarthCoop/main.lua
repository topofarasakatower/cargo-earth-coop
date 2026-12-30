-- CargoEarthCoop: shared dispatch board for Cargo Earth co-op (BeamMP server plugin, Lua 5.3).
-- Single file on purpose: copy it to <BeamMP server>/Resources/Server/CargoEarthCoop/main.lua.
-- The server holds only coordination state (offers, claims); every player's career stays local.
local CE = {}
CE.config = {
  proto = 1, addon = '0.15.0-coop.3',
  offerTtlSeconds = 600, claimOfflineTtlSeconds = 1800, sweepIntervalMs = 5000,
  maxOffersPerPublisher = 30, maxPublishBytes = 65536,
  convoyTtlSeconds = 7200, maxConvoySize = 4, maxConvoys = 32, announce = true,
  stateFile = 'Resources/Server/CargoEarthCoop/data/state.json',
}

function CE.newState(serverId)
  return { schema = 1, serverId = serverId or 'srv', rev = 0, seq = 0, convoySeq = 0,
    sharedSeq = 0, offers = {}, convoys = {}, sharedJobs = {}, marketListings = {}, marketTransactions = {} }
end

local function finite(n)
  return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge
end

local function marketTransferCar(car)
  if type(car) ~= 'table' or type(car.model) ~= 'string' or #car.model < 1 or #car.model > 128 then return nil end
  local out = { model = car.model }
  for _, key in ipairs({ 'key', 'name', 'kind' }) do
    if car[key] ~= nil then
      if type(car[key]) ~= 'string' or #car[key] > 128 then return nil end
      out[key] = car[key]
    end
  end
  for _, key in ipairs({ 'km', 'condition', 'paid' }) do
    if car[key] ~= nil then
      if not finite(car[key]) or car[key] < 0 or car[key] > (key == 'condition' and 1 or 1000000000) then return nil end
      out[key] = car[key]
    end
  end
  local budget = { nodes = 0, bytes = 0 }
  local function copy(value, depth)
    budget.nodes, depth = budget.nodes + 1, depth or 0
    if budget.nodes > 512 or depth > 10 then return nil end
    local t = type(value)
    if t == 'boolean' or finite(value) then return value end
    if t == 'string' then
      budget.bytes = budget.bytes + #value
      if #value > 4096 or budget.bytes > 24576 then return nil end
      return value
    end
    if t ~= 'table' then return nil end
    local result = {}
    for k, v in pairs(value) do
      if type(k) ~= 'string' and (type(k) ~= 'number' or k < 1 or k > 256 or k % 1 ~= 0) then return nil end
      local copied = copy(v, depth + 1)
      if copied == nil and v ~= nil then return nil end
      result[k] = copied
    end
    return result
  end
  for _, key in ipairs({ 'config', 'parts', 'faults' }) do
    if car[key] ~= nil then
      if type(car[key]) ~= 'table' then return nil end
      local copied = copy(car[key], 0)
      if not copied then return nil end
      out[key] = copied
    end
  end
  if out.config and out.config.model and out.config.model ~= out.model then return nil end
  return out
end

local function marketSummary(v)
  if type(v) ~= 'table' or type(v.model) ~= 'string' or #v.model < 1 or #v.model > 80
    or type(v.name) ~= 'string' or #v.name < 1 or #v.name > 120
    or not finite(v.price) or v.price < 1 or v.price > 1000000000
    or not finite(v.km) or v.km < 0 or v.km > 10000000
    or not finite(v.condition) or v.condition < 0 or v.condition > 1 then return nil end
  local out = { model = v.model, name = v.name, price = math.floor(v.price), km = math.floor(v.km), condition = v.condition }
  if type(v.specs) == 'table' then
    out.specs = {}
    local allowed = { power = true, powerKw = true, weightKg = true, torqueNm = true,
      topSpeedKph = true, seats = true, drivetrain = true, year = true }
    local count = 0
    for k, x in pairs(v.specs) do
      count = count + 1
      if count > 16 then return nil end
      if allowed[k] and (type(x) == 'string' and #x <= 80 or finite(x)) then out.specs[k] = x end
    end
  end
  if type(v.defects) == 'string' and #v.defects <= 240 then out.defects = v.defects
  elseif type(v.defects) == 'table' then
    out.defects = {}
    for i, x in ipairs(v.defects) do
      if i > 8 then break end
      if type(x) == 'string' and #x <= 80 then out.defects[#out.defects + 1] = x end
    end
  end
  return out
end

function CE.marketPublish(st, key, name, data, now, cfg)
  local summary = marketSummary(data)
  if not summary then return nil, 'bad_listing' end
  if #st.marketListings >= (cfg.maxMarketListings or 500) then return nil, 'full' end
  for _, listing in ipairs(st.marketListings) do
    if listing.ownerKey == key and listing.state == 'open' then listing.state = 'withdrawn' end
  end
  st.seq = st.seq + 1
  local listing = { listingId = 'ml' .. st.seq, rev = 1, ownerKey = key, ownerName = name,
    summary = summary, state = 'open', publishedAt = now, expiresAt = now + (cfg.marketListingTtlSeconds or 86400) }
  st.marketListings[#st.marketListings + 1] = listing
  st.rev = st.rev + 1
  return listing
end

function CE.marketWithdraw(st, key, id)
  for _, listing in ipairs(st.marketListings) do
    if listing.listingId == id and listing.ownerKey == key and listing.state == 'open' then
      listing.state, listing.rev = 'withdrawn', listing.rev + 1
      st.rev = st.rev + 1
      return true
    end
  end
  return nil, 'not_owner'
end

local function findMarketTransaction(st, id)
  for _, tx in ipairs(st.marketTransactions) do if tx.txId == id then return tx end end
end

function CE.marketReserve(st, buyer, listingId, expectedRev, txId, now)
  local existing = findMarketTransaction(st, txId)
  if existing then
    if existing.buyerKey == buyer and existing.listingId == listingId then return existing end
    return nil, 'conflict'
  end
  local listing
  for _, item in ipairs(st.marketListings) do if item.listingId == listingId then listing = item; break end end
  if not listing then return nil, 'gone' end
  if now > listing.expiresAt then return nil, 'expired' end
  if listing.state ~= 'open' or listing.rev ~= expectedRev or listing.ownerKey == buyer then return nil, 'stale' end
  local tx = { txId = txId, listingId = listingId, listingRev = listing.rev, sellerKey = listing.ownerKey,
    buyerKey = buyer, amount = listing.summary.price, status = 'reserved', createdAt = now }
  listing.state, listing.txId = 'reserved', txId
  st.marketTransactions[#st.marketTransactions + 1] = tx
  st.rev = st.rev + 1
  return tx
end

function CE.marketSellerConfirm(st, seller, txId, now, expectedRev)
  local tx = findMarketTransaction(st, txId)
  if not tx or tx.sellerKey ~= seller then return nil, 'not_participant' end
  if tx.status == 'confirmed' or tx.status == 'committed' then return tx end
  local listing
  for _, item in ipairs(st.marketListings) do if item.listingId == tx.listingId then listing = item; break end end
  if not listing or listing.state ~= 'reserved' or listing.rev ~= expectedRev then return nil, 'stale' end
  tx.status, tx.confirmedAt = 'confirmed', now
  st.rev = st.rev + 1
  return tx
end

function CE.marketCommit(st, buyer, txId, now)
  local tx = findMarketTransaction(st, txId)
  if not tx or tx.buyerKey ~= buyer then return nil, 'not_participant' end
  if tx.status == 'committed' then return tx end
  if tx.status ~= 'confirmed' then return nil, 'not_confirmed' end
  local listing
  for _, item in ipairs(st.marketListings) do if item.listingId == tx.listingId then listing = item; break end end
  if not listing or listing.state ~= 'reserved' then return nil, 'stale' end
  tx.status, tx.committedAt = 'committed', now
  listing.state, listing.ownerKey, listing.ownerName, listing.rev = 'sold', buyer, buyer, listing.rev + 1
  st.rev = st.rev + 1
  return tx
end

function CE.marketAbort(st, key, txId)
  local tx = findMarketTransaction(st, txId)
  if not tx or (tx.buyerKey ~= key and tx.sellerKey ~= key) then return nil, 'not_participant' end
  if tx.status == 'committed' then return nil, 'committed' end
  if tx.status == 'aborted' then return tx end
  tx.status = 'aborted'
  for _, listing in ipairs(st.marketListings) do
    if listing.listingId == tx.listingId and listing.state == 'reserved' then listing.state, listing.txId = 'open', nil end
  end
  st.rev = st.rev + 1
  return tx
end

function CE.marketReceipt(st, key, txId)
  local tx = findMarketTransaction(st, txId)
  if not tx or (tx.buyerKey ~= key and tx.sellerKey ~= key) then return nil end
  return { txId = tx.txId, listingId = tx.listingId, status = tx.status, buyer = tx.buyerKey == key,
    seller = tx.sellerKey == key, amount = tx.amount }
end

function CE.marketAck(st, key, txId)
  local tx = findMarketTransaction(st, txId)
  if not tx or (tx.buyerKey ~= key and tx.sellerKey ~= key) then return false end
  tx.acknowledged = tx.acknowledged or {}
  tx.acknowledged[key] = true
  return true
end

local function summaryOf(o)
  return { boardId = o.boardId, kind = o.kind, convoyable = o.convoyable, summary = o.summary,
    publishedBy = o.publishedBy, publishedByName = o.publishedByName, state = o.state,
    claimedBy = o.claimedBy, claimedByName = o.claimedByName, claimedAt = o.claimedAt,
    publishedAt = o.publishedAt, expiresAt = o.expiresAt }
end

function CE.summaryView(st)
  local out = {}
  for i, o in ipairs(st.offers) do out[i] = summaryOf(o) end
  return out
end

local function validDesc(d)
  if type(d) ~= 'table' then return false end
  if type(d.kind) ~= 'string' or d.kind == '' then return false end
  if type(d.summary) ~= 'table' or type(d.job) ~= 'table' then return false end
  if d.convoyable ~= nil and type(d.convoyable) ~= 'boolean' then return false end
  return true
end

-- Replaces the publisher's own unclaimed offers with a fresh batch.
function CE.publish(st, key, name, descs, now, cfg)
  if type(descs) ~= 'table' then return nil, 'bad_request' end
  if #descs > cfg.maxOffersPerPublisher then return nil, 'too_many' end
  for _, d in ipairs(descs) do if not validDesc(d) then return nil, 'bad_descriptor' end end
  local kept = {}
  for _, o in ipairs(st.offers) do
    if not (o.publishedBy == key and o.state == 'open') then kept[#kept + 1] = o end
  end
  for _, d in ipairs(descs) do
    st.seq = st.seq + 1
    kept[#kept + 1] = { boardId = tostring(st.seq), kind = d.kind, convoyable = d.convoyable == true,
      summary = d.summary, job = d.job, publishedBy = key, publishedByName = name,
      state = 'open', publishedAt = now, expiresAt = now + cfg.offerTtlSeconds }
  end
  st.offers = kept
  st.rev = st.rev + 1
  return true
end

-- Stable 8-hex key of ip|name (rolling hash, no bit ops so it runs on every Lua build); the raw address never leaves the server.
function CE.playerKey(name, ip)
  local s = tostring(ip or '') .. '|' .. tostring(name or '')
  local h = 7
  for i = 1, #s do
    h = (h * 131 + s:byte(i)) % 2147483647
  end
  return string.format('%08x', h)
end

local function findOffer(st, boardId)
  local id = tostring(boardId)
  for i, o in ipairs(st.offers) do if o.boardId == id then return i, o end end
end

local function findSharedJob(st, jobId)
  local id = tostring(jobId)
  for i, job in ipairs(st.sharedJobs or {}) do
    if job.jobId == id then return i, job end
  end
end

local function copyMembers(job, viewerKey)
  local out = {}
  for i, m in ipairs(job.members or {}) do
    out[i] = { key = m.key, name = m.name, role = m.role, status = m.status, joinedAt = m.joinedAt,
      mine = m.key == viewerKey }
  end
  return out
end

-- A shared job is a single server-owned contract. Local clients only hold projections for Cargo Earth's simulation.
function CE.createSharedJob(st, key, name, boardId, now, cfg)
  st.sharedJobs = st.sharedJobs or {}
  st.sharedSeq = st.sharedSeq or 0
  local _, offer = findOffer(st, boardId)
  if not offer then return nil, 'gone' end
  for _, existing in ipairs(st.sharedJobs) do
    if existing.boardId == tostring(boardId) then
      if existing.leaderKey == key then return existing end
      return nil, 'taken'
    end
  end
  if offer.state == 'claimed' then return nil, offer.claimedBy == key and 'gone' or 'taken' end
  if now > offer.expiresAt then return nil, 'expired' end
  st.sharedSeq = st.sharedSeq + 1
  local jobId = 'sj' .. tostring(st.sharedSeq)
  local job = {
    jobId = jobId, boardId = tostring(boardId), kind = offer.kind, summary = offer.summary, job = offer.job,
    leaderKey = key, leaderName = name, stage = 'accepted', rev = 1, status = 'active',
    createdAt = now, expiresAt = now + (cfg.sharedJobTtlSeconds or cfg.convoyTtlSeconds or CE.config.convoyTtlSeconds),
    members = { { key = key, name = name, role = 'driver', status = 'joined', joinedAt = now } },
    grants = {},
  }
  offer.state, offer.claimedBy, offer.claimedByName, offer.claimedAt = 'claimed', key, name, now
  offer.sharedJobId = jobId
  st.sharedJobs[#st.sharedJobs + 1] = job
  st.rev = st.rev + 1
  return job
end

function CE.joinSharedJob(st, key, name, jobId, now, cfg)
  local _, job = findSharedJob(st, jobId)
  if not job then return nil, 'gone' end
  if job.status ~= 'active' then return nil, 'closed' end
  if now > job.expiresAt then return nil, 'expired' end
  for _, m in ipairs(job.members) do
    if m.key == key then
      if m.status == 'offline' then
        m.status, m.updatedAt = 'joined', now
        job.rev, st.rev = job.rev + 1, st.rev + 1
      end
      return job
    end
  end
  if #job.members >= (cfg.maxCrewSize or cfg.maxConvoySize or CE.config.maxConvoySize) then return nil, 'full' end
  job.members[#job.members + 1] = { key = key, name = name, role = 'crew', status = 'joined', joinedAt = now }
  job.rev, st.rev = job.rev + 1, st.rev + 1
  return job
end

local SHARED_STAGES = { accepted = 'at_pickup', at_pickup = 'loaded', loaded = 'at_delivery' }

function CE.transitionSharedJob(st, key, jobId, expectedRev, action, now)
  local _, job = findSharedJob(st, jobId)
  if not job then return nil, 'gone' end
  if job.status ~= 'active' then return nil, 'terminal' end
  local _, member
  for i, m in ipairs(job.members) do if m.key == key then _, member = i, m; break end end
  if not member then return nil, 'not_member' end
  if member.status ~= 'joined' then return nil, 'offline' end
  if member.lastTransition and member.lastTransition.expectedRev == expectedRev
    and member.lastTransition.action == action then return job end
  if expectedRev ~= job.rev then return nil, 'stale' end
  if SHARED_STAGES[job.stage] ~= action then return nil, 'invalid_transition' end
  job.stage, job.rev = action, job.rev + 1
  job.updatedAt = now
  member.lastTransition = { expectedRev = expectedRev, action = action, resultRev = job.rev }
  st.rev = st.rev + 1
  return job
end

function CE.finishSharedJob(st, jobId, outcome, totalPay, now)
  local _, job = findSharedJob(st, jobId)
  if not job then return nil, 'gone' end
  if outcome ~= 'delivered' and outcome ~= 'canceled' and outcome ~= 'failed' then return nil, 'bad_outcome' end
  if outcome == 'delivered' and (type(totalPay) ~= 'number' or totalPay ~= totalPay or totalPay < 0
      or totalPay == math.huge) then return nil, 'invalid_pay' end
  if job.status == 'terminal' then
    if job.outcome ~= outcome then return nil, 'terminal' end
    return job.grants
  end
  if outcome == 'delivered' and job.stage ~= 'at_delivery' then return nil, 'invalid_transition' end
  job.status, job.outcome, job.finishedAt, job.rev = 'terminal', outcome, now, job.rev + 1
  job.grants = {}
  if outcome == 'delivered' then
    local eligible = {}
    for _, m in ipairs(job.members) do if m.status ~= 'canceled' then eligible[#eligible + 1] = m end end
    if #eligible > 0 then
      local total = math.floor(totalPay + 0.5)
      local share = math.floor(total / #eligible)
      local remainder = total - share * #eligible
      for _, m in ipairs(eligible) do
        local amount = share + (m.key == job.leaderKey and remainder or 0)
        job.grants[#job.grants + 1] = {
          grantId = job.jobId .. ':pay:' .. m.key, key = m.key, name = m.name, amount = amount, acknowledged = false,
        }
      end
    end
  end
  st.rev = st.rev + 1
  return job.grants
end

function CE.sharedJobView(job, viewerKey)
  if type(job) ~= 'table' then return nil end
  local mine
  for _, m in ipairs(job.members or {}) do if m.key == viewerKey then mine = m; break end end
  if not mine then return nil end
  return {
    jobId = job.jobId, boardId = job.boardId, kind = job.kind, summary = job.summary, job = job.job,
    leaderKey = job.leaderKey, leaderName = job.leaderName, role = mine.role, stage = job.stage, rev = job.rev,
    status = job.status, outcome = job.outcome, createdAt = job.createdAt, expiresAt = job.expiresAt,
    members = copyMembers(job, viewerKey),
  }
end

local function removeAt(st, i)
  table.remove(st.offers, i)
  st.rev = st.rev + 1
end

local function findConvoy(st, convoyId)
  local id = tostring(convoyId)
  for i, c in ipairs(st.convoys or {}) do if c.convoyId == id then return i, c end end
end

local function memberOf(c, key)
  for i, m in ipairs(c.members) do if m.key == key then return i, m end end
end

local function removeConvoyAt(st, i)
  table.remove(st.convoys, i)
  st.rev = st.rev + 1
end

function CE.claim(st, key, name, boardId, now, cfg)
  local i, o = findOffer(st, boardId)
  if not o then return nil, 'gone' end
  if o.state == 'claimed' then
    if o.claimedBy == key then return true, o.job, o.convoyId end
    return nil, 'taken'
  end
  if now > o.expiresAt then removeAt(st, i); return nil, 'expired' end
  o.state, o.claimedBy, o.claimedByName, o.claimedAt = 'claimed', key, name, now
  local convoyId = nil
  o.convoyId = nil
  st.convoys = st.convoys or {}
  if o.convoyable and #st.convoys < (cfg.maxConvoys or CE.config.maxConvoys) then
    st.convoySeq = (st.convoySeq or 0) + 1
    convoyId = 'c' .. st.convoySeq
    st.convoys[#st.convoys + 1] = { convoyId = convoyId, boardId = o.boardId, kind = o.kind,
      summary = o.summary, leaderJob = o.job, leaderKey = key, leaderName = name, joinOpen = true,
      createdAt = now, expiresAt = now + (cfg.convoyTtlSeconds or CE.config.convoyTtlSeconds),
      members = { { key = key, name = name, status = 'joined', joinedAt = now } } }
    o.convoyId = convoyId
  end
  st.rev = st.rev + 1
  return true, o.job, convoyId
end

function CE.convoyView(st)
  local out = {}
  for i, c in ipairs(st.convoys or {}) do
    local members = {}
    for j, m in ipairs(c.members) do
      members[j] = { key = m.key, name = m.name, status = m.status, joinedAt = m.joinedAt }
    end
    out[i] = { convoyId = c.convoyId, boardId = c.boardId, kind = c.kind, summary = c.summary,
      leaderKey = c.leaderKey, leaderName = c.leaderName, joinOpen = c.joinOpen,
      createdAt = c.createdAt, expiresAt = c.expiresAt, members = members }
  end
  return out
end

function CE.convoyJoin(st, key, name, convoyId, now, cfg)
  local i, c = findConvoy(st, convoyId)
  if not c then return nil, 'gone' end
  if now > c.expiresAt then removeConvoyAt(st, i); return nil, 'expired' end
  local _, m = memberOf(c, key)
  if m then
    if m.status == 'joined' or m.status == 'offline' then return true, c.leaderJob end
    return nil, 'closed'
  end
  if not c.joinOpen then return nil, 'closed' end
  if #c.members >= (cfg.maxConvoySize or CE.config.maxConvoySize) then return nil, 'full' end
  c.members[#c.members + 1] = { key = key, name = name, status = 'joined', joinedAt = now }
  st.rev = st.rev + 1
  return true, c.leaderJob
end

local function allDone(c)
  for _, m in ipairs(c.members) do
    if m.status ~= 'delivered' and m.status ~= 'canceled' then return false end
  end
  return true
end

-- Sets a member's status; a canceled leader closes the convoy to new joiners. Returns whether anything changed.
local function setMember(c, key, status, now)
  local _, m = memberOf(c, key)
  if not m then return false end
  local changed = false
  if m.status ~= status then m.status, m.updatedAt = status, now; changed = true end
  if c.leaderKey == key and status == 'canceled' and c.joinOpen then c.joinOpen = false; changed = true end
  return changed
end

function CE.close(st, key, boardId, outcome, now, cfg)
  local i, o = findOffer(st, boardId)
  if not o then return true end
  if o.claimedBy ~= key then return nil, 'not_yours' end
  local convoyId = o.convoyId
  if outcome == 'canceled' then
    o.state, o.claimedBy, o.claimedByName, o.claimedAt = 'open', nil, nil, nil
    o.convoyId = nil
    o.expiresAt = now + cfg.offerTtlSeconds
    st.rev = st.rev + 1
  else
    removeAt(st, i)
  end
  if convoyId then
    local ci, c = findConvoy(st, convoyId)
    if c and c.leaderKey == key then
      local changed = setMember(c, key, outcome == 'delivered' and 'delivered' or 'canceled', now)
      if allDone(c) then removeConvoyAt(st, ci)
      elseif changed then st.rev = st.rev + 1 end
    end
  end
  return true
end

function CE.convoyUpdate(st, key, convoyId, status, now, cfg)
  if status ~= 'delivered' and status ~= 'canceled' then return nil, 'bad_status' end
  local i, c = findConvoy(st, convoyId)
  if not c then return true end
  local _, m = memberOf(c, key)
  if not m then return nil, 'not_yours' end
  local changed = setMember(c, key, status, now)
  if allDone(c) then removeConvoyAt(st, i)
  elseif changed then st.rev = st.rev + 1 end
  return true
end

local function convoySetStatus(st, key, now, from, to)
  local changed = false
  for _, c in ipairs(st.convoys or {}) do
    local _, m = memberOf(c, key)
    if m and m.status == from then m.status, m.updatedAt = to, now; changed = true end
  end
  if changed then st.rev = st.rev + 1 end
  return changed
end

function CE.convoyDisconnect(st, key, now) return convoySetStatus(st, key, now, 'joined', 'offline') end
function CE.convoyReconnect(st, key, now) return convoySetStatus(st, key, now, 'offline', 'joined') end

function CE.sweep(st, now, cfg, offlineSince)
  offlineSince = offlineSince or {}
  local changed = false
  local offlineTtl = cfg.claimOfflineTtlSeconds or CE.config.claimOfflineTtlSeconds
  for i = #st.offers, 1, -1 do
    local o = st.offers[i]
    local drop = false
    if o.state == 'open' then
      drop = now > o.expiresAt
    else
      local off = offlineSince[o.claimedBy]
      drop = off ~= nil and (now - off) >= offlineTtl
    end
    if drop then table.remove(st.offers, i); st.rev = st.rev + 1; changed = true end
  end
  st.convoys = st.convoys or {}
  for i = #st.convoys, 1, -1 do
    local c = st.convoys[i]
    local drop = now > c.expiresAt
    local convoyChanged = false
    for _, m in ipairs(c.members) do
      local off = offlineSince[m.key]
      if m.status == 'offline' and off ~= nil and (now - off) >= offlineTtl then
        m.status, m.updatedAt = 'canceled', now
        if c.leaderKey == m.key then c.joinOpen = false end
        convoyChanged = true
      end
    end
    if allDone(c) then drop = true end
    if drop then
      table.remove(st.convoys, i); st.rev = st.rev + 1; changed = true
    elseif convoyChanged then
      st.rev = st.rev + 1; changed = true
    end
  end
  return changed
end

function CE.validState(st)
  if not (type(st) == 'table' and st.schema == 1 and type(st.serverId) == 'string'
    and type(st.rev) == 'number' and type(st.seq) == 'number' and type(st.offers) == 'table') then return false end
  if st.convoys ~= nil and type(st.convoys) ~= 'table' then return false end
  if st.convoySeq ~= nil and type(st.convoySeq) ~= 'number' then return false end
  if st.sharedJobs ~= nil and type(st.sharedJobs) ~= 'table' then return false end
  if st.sharedSeq ~= nil and type(st.sharedSeq) ~= 'number' then return false end
  if st.marketListings ~= nil and type(st.marketListings) ~= 'table' then return false end
  if st.marketTransactions ~= nil and type(st.marketTransactions) ~= 'table' then return false end
  return true
end

function CE.defaultFs()
  return {
    read = function(path)
      local f = io.open(path, 'rb'); if not f then return nil end
      local s = f:read('*a'); f:close(); return s
    end,
    write = function(path, s)
      local f = io.open(path, 'wb'); if not f then return false end
      local ok = f:write(s); f:close(); return ok ~= nil
    end,
    remove = function(path) os.remove(path) end,
    rename = function(a, b) return os.rename(a, b) ~= nil end,
  }
end

function CE.loadState(fs, path, decode)
  for _, item in ipairs({ { path, 'main' }, { path .. '.bak', 'bak' } }) do
    local raw = fs.read(item[1])
    if raw then
      local ok, st = pcall(decode, raw)
      if ok and CE.validState(st) then return st, item[2] end
    end
  end
  return nil, nil
end

function CE.saveState(fs, path, st, encode)
  local okE, text = pcall(encode, st)
  if not okE or type(text) ~= 'string' then return false, 'encode' end
  local tmp = path .. '.tmp'
  if not fs.write(tmp, text) then return false, 'write' end
  local old = fs.read(path)
  if old then fs.write(path .. '.bak', old) end
  fs.remove(path)
  if not fs.rename(tmp, path) then
    if not fs.write(path, text) then return false, 'rename' end
    fs.remove(tmp)
  end
  return true
end

local function newServerId()
  local t = {}
  for i = 1, 8 do t[i] = string.format('%x', math.random(0, 15)) end
  return table.concat(t)
end

local function ipOf(mp, pid)
  if type(mp.GetPlayerIdentifiers) ~= 'function' then return nil end
  local ok, ids = pcall(mp.GetPlayerIdentifiers, pid)
  if ok and type(ids) == 'table' and type(ids.ip) == 'string' then return ids.ip end
  return nil
end

local function nameOf(mp, pid)
  if type(mp.GetPlayerName) ~= 'function' then return 'Player' end
  local ok, n = pcall(mp.GetPlayerName, pid)
  if ok and type(n) == 'string' and n ~= '' then return n end
  return 'Player'
end

function CE.newRuntime(env)
  local cfg = {}
  for k, v in pairs(CE.config) do cfg[k] = v end
  if type(env.config) == 'table' then for k, v in pairs(env.config) do cfg[k] = v end end
  local rt = { env = env, config = cfg, sessions = {}, offlineSince = {}, state = nil }
  rt.fs = env.fs or CE.defaultFs()
  rt.nowFn = env.now or os.time
  rt.path = env.statePath or cfg.stateFile
  rt.log = env.log or print
  rt.mp, rt.util = env.mp, env.util
  return setmetatable(rt, { __index = CE.runtime })
end

CE.runtime = {}

function CE.runtime:decode(data)
  if type(data) == 'string' then
    local ok, m = pcall(self.util.JsonDecode, data)
    if ok and type(m) == 'table' then return m end
    return nil
  end
  if type(data) == 'table' then return data end
  return nil
end

function CE.runtime:persist()
  local ok, err = CE.saveState(self.fs, self.path, self.state, self.util.JsonEncode)
  if not ok then self.log('[CargoEarthCoop] could not save state: ' .. tostring(err)) end
  return ok
end

function CE.runtime:boot()
  if self.state then return true end
  local st, src = CE.loadState(self.fs, self.path, self.util.JsonDecode)
  if st then
    st.convoys = type(st.convoys) == 'table' and st.convoys or {}
    st.convoySeq = type(st.convoySeq) == 'number' and st.convoySeq or 0
    st.sharedJobs = type(st.sharedJobs) == 'table' and st.sharedJobs or {}
    st.sharedSeq = type(st.sharedSeq) == 'number' and st.sharedSeq or 0
    st.marketListings = type(st.marketListings) == 'table' and st.marketListings or {}
    st.marketTransactions = type(st.marketTransactions) == 'table' and st.marketTransactions or {}
    self.state = st
    if src == 'bak' then
      self.log('[CargoEarthCoop] state.json unreadable; restored from state.json.bak')
      self:persist()
    end
    return true
  end
  if self.fs.read(self.path) ~= nil or self.fs.read(self.path .. '.bak') ~= nil then
    self.log('[CargoEarthCoop] state files unreadable; starting with an empty board')
  end
  self.state = CE.newState(newServerId())
  self:persist()
  return true
end

function CE.runtime:send(pid, event, payload)
  pcall(self.mp.TriggerClientEvent, pid, event, self.util.JsonEncode(payload))
end

function CE.runtime:onlineList()
  local seen, list = {}, {}
  for _, s in pairs(self.sessions) do
    if not seen[s.key] then seen[s.key] = true; list[#list + 1] = { key = s.key, name = s.name } end
  end
  table.sort(list, function(a, b) if a.key == b.key then return a.name < b.name end return a.key < b.key end)
  return list
end

function CE.runtime:announce(text)
  if self.config.announce == true and type(self.mp.SendChatMessage) == 'function' then
    pcall(self.mp.SendChatMessage, -1, '[Cargo Earth] ' .. tostring(text))
  end
end

function CE.runtime:convoyTitles()
  local t = {}
  for _, c in ipairs(self.state.convoys or {}) do
    t[c.convoyId] = (c.summary and c.summary.title) or 'convoy'
  end
  return t
end

function CE.runtime:announceEnded(before)
  local present = {}
  for _, c in ipairs(self.state.convoys or {}) do present[c.convoyId] = true end
  local ids = {}
  for id in pairs(before) do if not present[id] then ids[#ids + 1] = id end end
  table.sort(ids)
  for _, id in ipairs(ids) do self:announce('Convoy ended: ' .. tostring(before[id])) end
end

function CE.runtime:broadcastBoard()
  local msg = { rev = self.state.rev, board = CE.summaryView(self.state), convoys = CE.convoyView(self.state),
    online = self:onlineList() }
  for _, s in pairs(self.sessions) do self:send(s.pid, 'ceCoopBoard', msg) end
  self:broadcastSharedJobs()
end

function CE.runtime:sharedStateFor(key)
  local view, grants = nil, {}
  for _, job in ipairs(self.state.sharedJobs or {}) do
    local member
    for _, m in ipairs(job.members or {}) do if m.key == key then member = m; break end end
    if member and (member.status == 'joined' or member.status == 'offline') and not view then
      view = CE.sharedJobView(job, key)
    end
    for _, grant in ipairs(job.grants or {}) do
      if grant.key == key and not grant.acknowledged then
        grants[#grants + 1] = {
          jobId = job.jobId, grantId = grant.grantId, amount = grant.amount,
          outcome = job.outcome, title = (job.summary and job.summary.title) or '',
        }
      end
    end
  end
  return view, grants
end

function CE.runtime:sendSharedState(session)
  local view, grants = self:sharedStateFor(session.key)
  if view or #grants > 0 then self:send(session.pid, 'ceCoopSharedJob', { job = view }) end
  for _, grant in ipairs(grants) do self:send(session.pid, 'ceCoopSharedGrant', grant) end
end

function CE.runtime:broadcastSharedJobs()
  for _, session in pairs(self.sessions) do self:sendSharedState(session) end
end

-- Sessions are keyed by the pid as text so a numeric pid in one event and its string form in another still match.
local function pidKey(pid) return tostring(pid) end

-- Ephemeral cosmetic traffic only; no career data or client vehicle commands.
local function trafficPoint(p)
  if type(p) ~= 'table' or #p ~= 3 then return nil end
  for i, limit in ipairs({90, 180, 100000}) do
    if type(p[i]) ~= 'number' or p[i] ~= p[i] or math.abs(p[i]) > limit then return nil end
  end
  return {p[1], p[2], p[3]}
end
local function trafficEarthPoint(p)
  local lat, lon, radius = math.rad(p[1]), math.rad(p[2]), 6371000 + p[3]
  return {radius*math.cos(lat)*math.cos(lon), radius*math.cos(lat)*math.sin(lon), radius*math.sin(lat)}
end
local function trafficOrientation(p, a, b)
  p, a, b = trafficEarthPoint(p), trafficEarthPoint(a), trafficEarthPoint(b)
  local x, y = {}, {}
  for i = 1, 3 do x[i], y[i] = a[i]-p[i], b[i]-p[i] end
  local xx, yy = x[1]^2+x[2]^2+x[3]^2, y[1]^2+y[2]^2+y[3]^2
  local xy = x[1]*y[1]+x[2]*y[2]+x[3]*y[3]
  -- References represent ten-metre axes, not arbitrary remote geometry.
  return xx >= 1 and xx <= 10000 and yy >= 1 and yy <= 10000 and xx*yy-xy^2 > .01*xx*yy
end
function CE.trafficCars(rows)
  if type(rows) ~= 'table' or #rows > 150 then return nil end
  local out, ids = {}, {}
  for k in pairs(rows) do if type(k) ~= 'number' or k % 1 ~= 0 or k < 1 or k > #rows then return nil end end
  for _, r in ipairs(rows) do
    if type(r) ~= 'table' or type(r.id) ~= 'number' or r.id < 1 or r.id > 1e9 or r.id % 1 ~= 0
      or ids[r.id] or type(r.model) ~= 'string' or #r.model > 64 or not r.model:match('^[%w_%-]+$') then return nil end
    local p, a, b = trafficPoint(r.p), trafficPoint(r.a), trafficPoint(r.b)
    if not p or not a or not b or type(r.colors) ~= 'table' or #r.colors ~= 3 then return nil end
    if not trafficOrientation(p, a, b) then return nil end
    local colors = {}
    for i = 1, 3 do
      local c = r.colors[i]
      if type(c) ~= 'string' or #c > 96 or not c:match('^[%d%.eE%+%- ]+$') then return nil end
      colors[i] = c
    end
    ids[r.id] = true
    out[#out + 1] = {id = r.id, model = r.model, p = p, a = a, b = b, colors = colors}
  end
  return out
end
function CE.runtime:trafficState()
  if not self.traffic then self.traffic = {members = {}, epoch = 0, token = newServerId(), seq = 0} end
  return self.traffic
end
function CE.runtime:electTraffic()
  local t = self:trafficState()
  if t.leader and t.members[t.leader] then return false end
  local keys = {}
  for k in pairs(t.members) do keys[#keys + 1] = k end
  table.sort(keys)
  t.leader, t.epoch, t.seq, t.frame = keys[1], t.epoch + 1, 0, nil
  t.bucket, t.count = nil, 0
  return true
end
function CE.runtime:trafficRole(k)
  local t = self:trafficState()
  local s = self.sessions[k]
  if s then self:send(s.pid, 'ceCoopTrafficRole', {token = t.token, epoch = t.epoch, leader = k == t.leader}) end
end
function CE.runtime:sweepTraffic()
  local t, now = self:trafficState(), self.nowFn()
  for k, seen in pairs(t.members) do
    if not self.sessions[k] or now - seen >= 6 then t.members[k] = nil end
  end
  if self:electTraffic() then for k in pairs(t.members) do self:trafficRole(k) end end
end
function CE.runtime:onTrafficJoin(pid, data)
  local k = pidKey(pid)
  if not self.sessions[k] or type(data) == 'string' and #data > 256 then return end
  local m = self:decode(data)
  if not m or type(m.enabled) ~= 'boolean' then return end
  self:sweepTraffic()
  local t, now = self:trafficState(), self.nowFn()
  if m.enabled and t.members[k] and now - t.members[k] < 1 then return end
  t.members[k] = m.enabled and now or nil
  local changed = self:electTraffic()
  if changed then for key in pairs(t.members) do self:trafficRole(key) end
  elseif m.enabled then self:trafficRole(k) end
  if m.enabled and t.frame and now - t.frameAt < 3 then self:send(pid, 'ceCoopTrafficFrame', t.frame) end
end
function CE.runtime:onTrafficFrame(pid, data)
  local k = pidKey(pid)
  local t, now = self:trafficState(), self.nowFn()
  if k ~= t.leader or not self.sessions[k] or not t.members[k] or now - t.members[k] >= 6
    or type(data) == 'string' and #data > 98304 then return end
  local m = self:decode(data)
  if not m or m.token ~= t.token or m.epoch ~= t.epoch or type(m.seq) ~= 'number'
    or m.seq % 1 ~= 0 or m.seq <= t.seq or m.seq > 1e9 then return end
  if t.bucket ~= now then t.bucket, t.count = now, 0 end
  if t.count >= 5 then return end
  local cars = CE.trafficCars(m.cars)
  if not cars then return end
  t.count, t.seq, t.frameAt = t.count + 1, m.seq, now
  t.frame = {token = t.token, epoch = t.epoch, seq = m.seq, cars = cars}
  for key in pairs(t.members) do
    if key ~= k and self.sessions[key] then self:send(self.sessions[key].pid, 'ceCoopTrafficFrame', t.frame) end
  end
end

function CE.runtime:hasSessionKey(key)
  for _, s in pairs(self.sessions) do if s.key == key then return true end end
  return false
end

function CE.runtime:onHello(pid, data)
  local msg = self:decode(data); if not msg then return end
  local cfg = self.config
  if msg.proto ~= cfg.proto or msg.addon ~= cfg.addon then
    self:send(pid, 'ceCoopRefused', { reason = 'version' })
    return
  end
  local name = nameOf(self.mp, pid)
  local key = CE.playerKey(name, ipOf(self.mp, pid))
  self.sessions[pidKey(pid)] = { pid = pid, key = key, name = name }
  self.offlineSince[key] = nil
  local changed = CE.convoyReconnect(self.state, key, self.nowFn())
  for _, job in ipairs(self.state.sharedJobs or {}) do
    for _, member in ipairs(job.members or {}) do
      if member.key == key and member.status == 'offline' then
        member.status, member.updatedAt = 'joined', self.nowFn()
        job.rev, self.state.rev = job.rev + 1, self.state.rev + 1
        changed = true
      end
    end
  end
  if changed then self:persist() end
  local st = self.state
  self:send(pid, 'ceCoopWelcome', { proto = cfg.proto, serverId = st.serverId, playerKey = key,
    rev = st.rev, board = CE.summaryView(st), convoys = CE.convoyView(st), online = self:onlineList(),
    sharedJob = (self:sharedStateFor(key)),
    config = { offerTtlSeconds = cfg.offerTtlSeconds, maxOffersPerPublisher = cfg.maxOffersPerPublisher,
      convoyTtlSeconds = cfg.convoyTtlSeconds, maxConvoySize = cfg.maxConvoySize,
      trafficSync = 1, trafficToken = self:trafficState().token } })
  self:sendSharedState(self.sessions[pidKey(pid)])
  local market = self:marketStateFor(key)
  self:send(pid, 'ceCoopMarketState', market)
  self:broadcastBoard()
end

function CE.runtime:onBoardPublish(pid, data)
  local s = self.sessions[pidKey(pid)]; if not s then return end
  local msg = self:decode(data); if not msg or type(msg.offers) ~= 'table' then return end
  local okEnc, enc = pcall(self.util.JsonEncode, msg)
  if okEnc and type(enc) == 'string' and #enc > self.config.maxPublishBytes then
    self:send(pid, 'ceCoopBoardError', { err = 'too_large' })
    return
  end
  local ok, err = CE.publish(self.state, s.key, s.name, msg.offers, self.nowFn(), self.config)
  if not ok then self:send(pid, 'ceCoopBoardError', { err = err or 'bad_request' }); return end
  self:persist()
  self:broadcastBoard()
end

function CE.runtime:onBoardClaim(pid, data)
  local s = self.sessions[pidKey(pid)]; if not s then return end
  local msg = self:decode(data); if not msg then return end
  local id = tostring(msg.boardId)
  local before = self.state.rev
  local ok, res, conv = CE.claim(self.state, s.key, s.name, id, self.nowFn(), self.config)
  if ok then
    self:send(s.pid, 'ceCoopClaimResult', { boardId = id, ok = true, job = res, convoyId = conv })
    self:persist()
    if conv then
      local title = 'convoy'
      for _, c in ipairs(self.state.convoys or {}) do
        if c.convoyId == conv then title = (c.summary and c.summary.title) or title; break end
      end
      self:announce(s.name .. ' started a convoy: ' .. tostring(title))
    end
    self:broadcastBoard()
  else
    self:send(s.pid, 'ceCoopClaimResult', { boardId = id, ok = false, err = res })
    if self.state.rev ~= before then self:persist(); self:broadcastBoard() end
  end
end

function CE.runtime:onBoardClose(pid, data)
  local s = self.sessions[pidKey(pid)]; if not s then return end
  local msg = self:decode(data); if not msg then return end
  local outcome = msg.outcome
  if outcome ~= 'delivered' and outcome ~= 'canceled' and outcome ~= 'failed' then return end
  local before = self.state.rev
  local titles = self:convoyTitles()
  local ok = CE.close(self.state, s.key, msg.boardId, outcome, self.nowFn(), self.config)
  if ok and self.state.rev ~= before then
    self:persist(); self:announceEnded(titles); self:broadcastBoard()
  end
end

function CE.runtime:onDisconnect(pid)
  self:trafficState().members[pidKey(pid)] = nil
  self:sweepTraffic()
  local pk = pidKey(pid)
  local s = self.sessions[pk]; if not s then return end
  self.sessions[pk] = nil
  if not self:hasSessionKey(s.key) then
    local now = self.nowFn()
    self.offlineSince[s.key] = now
    local changed = CE.convoyDisconnect(self.state, s.key, now)
    for _, job in ipairs(self.state.sharedJobs or {}) do
      for _, member in ipairs(job.members or {}) do
        if member.key == s.key and member.status == 'joined' then
          member.status, member.updatedAt = 'offline', now
          job.rev, self.state.rev = job.rev + 1, self.state.rev + 1
          changed = true
        end
      end
    end
    if changed then self:persist() end
  end
  self:broadcastBoard()
end

function CE.runtime:onConvoyJoin(pid, data)
  local s = self.sessions[pidKey(pid)]; if not s then return end
  local msg = self:decode(data); if not msg then return end
  local id = tostring(msg.convoyId or '')
  local before = self:convoyTitles()
  local revBefore = self.state.rev
  local ok, res = CE.convoyJoin(self.state, s.key, s.name, id, self.nowFn(), self.config)
  if ok then
    self:send(s.pid, 'ceCoopConvoyJob', { convoyId = id, ok = true, job = res })
    if self.state.rev ~= revBefore then
      local title = 'convoy'
      for _, c in ipairs(self.state.convoys or {}) do
        if c.convoyId == id then title = (c.summary and c.summary.title) or title; break end
      end
      self:announce(s.name .. ' joined the convoy: ' .. tostring(title))
      self:persist()
      self:broadcastBoard()
    end
  else
    self:send(s.pid, 'ceCoopConvoyJob', { convoyId = id, ok = false, err = res })
    if self.state.rev ~= revBefore then self:persist(); self:announceEnded(before); self:broadcastBoard() end
  end
end

function CE.runtime:onConvoyUpdate(pid, data)
  local s = self.sessions[pidKey(pid)]; if not s then return end
  local msg = self:decode(data); if not msg then return end
  local before = self:convoyTitles()
  local revBefore = self.state.rev
  local ok = CE.convoyUpdate(self.state, s.key, tostring(msg.convoyId or ''), msg.status, self.nowFn(), self.config)
  if ok and self.state.rev ~= revBefore then
    self:persist(); self:announceEnded(before); self:broadcastBoard()
  end
end

function CE.runtime:onSharedJoin(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data); if not msg then return end
  local job, err
  if msg.boardId ~= nil then
    job, err = CE.createSharedJob(self.state, session.key, session.name, msg.boardId, self.nowFn(), self.config)
  elseif msg.jobId ~= nil then
    job, err = CE.joinSharedJob(self.state, session.key, session.name, msg.jobId, self.nowFn(), self.config)
  else
    err = 'bad_request'
  end
  if not job then
    self:send(session.pid, 'ceCoopSharedError', { jobId = msg.jobId, boardId = msg.boardId, err = err or 'bad_request' })
    return
  end
  self:persist()
  self:broadcastBoard()
end

function CE.runtime:onSharedTransition(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data); if not msg then return end
  local job
  for _, candidate in ipairs(self.state.sharedJobs or {}) do
    if tostring(candidate.jobId) == tostring(msg.jobId or '') then job = candidate; break end
  end
  if not job then
    self:send(session.pid, 'ceCoopSharedError', { jobId = msg.jobId, err = 'gone' })
    return
  end
  local before = self.state.rev
  local result, err
  if msg.action == 'delivered' or msg.action == 'canceled' or msg.action == 'failed' then
    local member
    for _, candidate in ipairs(job.members or {}) do if candidate.key == session.key then member = candidate; break end end
    if not member then err = 'not_member'
    elseif member.status ~= 'joined' then err = 'offline'
    elseif job.status ~= 'terminal' and msg.expectedRev ~= job.rev then err = 'stale'
    else result, err = CE.finishSharedJob(self.state, job.jobId, msg.action, msg.totalPay, self.nowFn()) end
  else
    result, err = CE.transitionSharedJob(self.state, session.key, msg.jobId, msg.expectedRev, msg.action, self.nowFn())
  end
  if not result then
    self:send(session.pid, 'ceCoopSharedError', { jobId = msg.jobId, err = err or 'bad_request' })
    return
  end
  if self.state.rev ~= before then self:persist(); self:broadcastBoard() end
end

function CE.runtime:onSharedGrantAck(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data); if not msg or type(msg.grantId) ~= 'string' then return end
  for _, job in ipairs(self.state.sharedJobs or {}) do
    for _, grant in ipairs(job.grants or {}) do
      if grant.grantId == msg.grantId and grant.key == session.key and not grant.acknowledged then
        grant.acknowledged = true
        job.rev, self.state.rev = job.rev + 1, self.state.rev + 1
        self:persist()
        self:broadcastBoard()
        return
      end
    end
  end
end

function CE.runtime:marketStateFor(key)
  local out = { listings = {}, transactions = {} }
  for _, listing in ipairs(self.state.marketListings or {}) do
    out.listings[#out.listings + 1] = { listingId = listing.listingId, rev = listing.rev, ownerKey = listing.ownerKey,
      ownerName = listing.ownerName, summary = listing.summary, state = listing.state, expiresAt = listing.expiresAt }
  end
  for _, tx in ipairs(self.state.marketTransactions or {}) do
    if tx.buyerKey == key or tx.sellerKey == key then
      out.transactions[#out.transactions + 1] = CE.marketReceipt(self.state, key, tx.txId)
    end
  end
  return out
end

function CE.runtime:broadcastMarket()
  for _, session in pairs(self.sessions) do
    self:send(session.pid, 'ceCoopMarketState', self:marketStateFor(session.key))
  end
end

function CE.runtime:marketResult(session, action, result, err)
  self:send(session.pid, 'ceCoopMarketResult', { action = action, result = result, err = err })
end

function CE.runtime:onMarketPublish(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data)
  local okEnc, enc = pcall(self.util.JsonEncode, msg)
  if not okEnc or type(enc) ~= 'string' or #enc > self.config.maxPublishBytes then
    self:marketResult(session, 'publish', nil, 'too_large'); return
  end
  local listing, err = CE.marketPublish(self.state, session.key, session.name, msg, self.nowFn(), self.config)
  if not listing then self:marketResult(session, 'publish', nil, err); return end
  self:persist()
  self:marketResult(session, 'publish', { listingId = listing.listingId, rev = listing.rev })
  self:broadcastMarket()
end

function CE.runtime:onMarketWithdraw(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data); if not msg then return end
  local ok, err = CE.marketWithdraw(self.state, session.key, tostring(msg.listingId or ''))
  if not ok then self:marketResult(session, 'withdraw', nil, err); return end
  self:persist(); self:marketResult(session, 'withdraw', true); self:broadcastMarket()
end

function CE.runtime:onMarketReserve(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data); if not msg or type(msg.txId) ~= 'string' or #msg.txId < 1 or #msg.txId > 80 then return end
  local tx, err = CE.marketReserve(self.state, session.key, tostring(msg.listingId or ''),
    msg.listingRev, msg.txId, self.nowFn())
  if not tx then self:marketResult(session, 'reserve', nil, err); return end
  self:persist(); self:marketResult(session, 'reserve', CE.marketReceipt(self.state, session.key, tx.txId))
  self:broadcastMarket()
end

function CE.runtime:onMarketSellerConfirm(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data); if not msg or type(msg.txId) ~= 'string' then return end
  local car = marketTransferCar(msg.car)
  local okEnc, enc = pcall(self.util.JsonEncode, car)
  if not car or not okEnc or type(enc) ~= 'string' or #enc > 32768 then
    self:marketResult(session, 'sellerConfirm', nil, 'bad_transfer'); return
  end
  local tx, err = CE.marketSellerConfirm(self.state, session.key, msg.txId, self.nowFn(), msg.listingRev)
  if not tx then self:marketResult(session, 'sellerConfirm', nil, err); return end
  self:persist(); self:marketResult(session, 'sellerConfirm', CE.marketReceipt(self.state, session.key, tx.txId))
  self:broadcastMarket()
  for _, buyer in pairs(self.sessions) do
    if buyer.key == tx.buyerKey then
      self:send(buyer.pid, 'ceCoopMarketTransfer', { txId = tx.txId, car = car })
      break
    end
  end
end

function CE.runtime:onMarketCommit(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data); if not msg or type(msg.txId) ~= 'string' then return end
  local tx, err = CE.marketCommit(self.state, session.key, msg.txId, self.nowFn())
  if not tx then self:marketResult(session, 'commit', nil, err); return end
  self:persist(); self:marketResult(session, 'commit', CE.marketReceipt(self.state, session.key, tx.txId))
  self:broadcastMarket()
end

function CE.runtime:onMarketAbort(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data); if not msg or type(msg.txId) ~= 'string' then return end
  local tx, err = CE.marketAbort(self.state, session.key, msg.txId)
  if not tx then self:marketResult(session, 'abort', nil, err); return end
  self:persist(); self:marketResult(session, 'abort', CE.marketReceipt(self.state, session.key, tx.txId))
  self:broadcastMarket()
end

function CE.runtime:onMarketReceiptAck(pid, data)
  local session = self.sessions[pidKey(pid)]; if not session then return end
  local msg = self:decode(data); if not msg or type(msg.txId) ~= 'string' then return end
  local ok = CE.marketAck(self.state, session.key, msg.txId)
  if ok then self:persist() end
  self:marketResult(session, 'ack', ok)
end

function CE.runtime:onSweep()
  self:sweepTraffic()
  local before = self:convoyTitles()
  if CE.sweep(self.state, self.nowFn(), self.config, self.offlineSince) then
    self:persist()
    self:announceEnded(before)
    self:broadcastBoard()
  end
end

local active = nil

function CE_onHello(pid, data) if active then active:onHello(pid, data) end end
function CE_onTrafficJoin(pid, data) if active then active:onTrafficJoin(pid, data) end end
function CE_onTrafficFrame(pid, data) if active then active:onTrafficFrame(pid, data) end end
function CE_onBoardPublish(pid, data) if active then active:onBoardPublish(pid, data) end end
function CE_onBoardClaim(pid, data) if active then active:onBoardClaim(pid, data) end end
function CE_onBoardClose(pid, data) if active then active:onBoardClose(pid, data) end end
function CE_onConvoyJoin(pid, data) if active then active:onConvoyJoin(pid, data) end end
function CE_onConvoyUpdate(pid, data) if active then active:onConvoyUpdate(pid, data) end end
function CE_onSharedJoin(pid, data) if active then active:onSharedJoin(pid, data) end end
function CE_onSharedTransition(pid, data) if active then active:onSharedTransition(pid, data) end end
function CE_onSharedGrantAck(pid, data) if active then active:onSharedGrantAck(pid, data) end end
function CE_onMarketPublish(pid, data) if active then active:onMarketPublish(pid, data) end end
function CE_onMarketWithdraw(pid, data) if active then active:onMarketWithdraw(pid, data) end end
function CE_onMarketReserve(pid, data) if active then active:onMarketReserve(pid, data) end end
function CE_onMarketSellerConfirm(pid, data) if active then active:onMarketSellerConfirm(pid, data) end end
function CE_onMarketCommit(pid, data) if active then active:onMarketCommit(pid, data) end end
function CE_onMarketAbort(pid, data) if active then active:onMarketAbort(pid, data) end end
function CE_onMarketReceiptAck(pid, data) if active then active:onMarketReceiptAck(pid, data) end end
function CE_onDisconnect(pid) if active then active:onDisconnect(pid) end end
function CE_onSweep() if active then active:onSweep() end end

function CE.install(MP, Util, opts)
  opts = opts or {}
  math.randomseed(os.time())
  local rt = CE.newRuntime({ mp = MP, util = Util, fs = opts.fs or CE.defaultFs(),
    now = opts.now or os.time, statePath = opts.statePath or CE.config.stateFile,
    log = opts.log or print, config = opts.config })
  active = rt
  rt:boot()
  MP.RegisterEvent('ceCoopHello', 'CE_onHello')
  MP.RegisterEvent('ceCoopTrafficJoin', 'CE_onTrafficJoin')
  MP.RegisterEvent('ceCoopTrafficFrame', 'CE_onTrafficFrame')
  MP.RegisterEvent('ceCoopBoardPublish', 'CE_onBoardPublish')
  MP.RegisterEvent('ceCoopBoardClaim', 'CE_onBoardClaim')
  MP.RegisterEvent('ceCoopBoardClose', 'CE_onBoardClose')
  MP.RegisterEvent('ceCoopConvoyJoin', 'CE_onConvoyJoin')
  MP.RegisterEvent('ceCoopConvoyUpdate', 'CE_onConvoyUpdate')
  MP.RegisterEvent('ceCoopSharedJoin', 'CE_onSharedJoin')
  MP.RegisterEvent('ceCoopSharedTransition', 'CE_onSharedTransition')
  MP.RegisterEvent('ceCoopSharedGrantAck', 'CE_onSharedGrantAck')
  MP.RegisterEvent('ceCoopMarketPublish', 'CE_onMarketPublish')
  MP.RegisterEvent('ceCoopMarketWithdraw', 'CE_onMarketWithdraw')
  MP.RegisterEvent('ceCoopMarketReserve', 'CE_onMarketReserve')
  MP.RegisterEvent('ceCoopMarketSellerConfirm', 'CE_onMarketSellerConfirm')
  MP.RegisterEvent('ceCoopMarketCommit', 'CE_onMarketCommit')
  MP.RegisterEvent('ceCoopMarketAbort', 'CE_onMarketAbort')
  MP.RegisterEvent('ceCoopMarketReceiptAck', 'CE_onMarketReceiptAck')
  MP.RegisterEvent('onPlayerDisconnect', 'CE_onDisconnect')
  MP.RegisterEvent('ceCoopSweep', 'CE_onSweep')
  if MP.CreateEventTimer then MP.CreateEventTimer('ceCoopSweep', rt.config.sweepIntervalMs) end
  return rt
end

_G.CE = CE
if rawget(_G, 'MP') and rawget(_G, 'MP').RegisterEvent and rawget(_G, 'Util') then
  CE.install(MP, Util)
end
return CE
