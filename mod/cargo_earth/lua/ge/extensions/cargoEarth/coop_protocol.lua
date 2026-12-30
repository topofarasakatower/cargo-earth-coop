-- Cargo Earth Co-op: pure helpers for turning a local offer into a shared board descriptor.
local towRules = require('cargoEarth/tow')
local P = {}

local function finite(n)
  return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge
end

-- Marketplace summaries intentionally exclude local garage, damage, ownership and career fields.
function P.marketListing(v)
  if type(v) ~= 'table' or type(v.model) ~= 'string' or #v.model < 1 or #v.model > 80
    or type(v.name) ~= 'string' or #v.name < 1 or #v.name > 120
    or not finite(v.price) or v.price < 1 or v.price > 1000000000
    or not finite(v.km) or v.km < 0 or v.km > 10000000
    or not finite(v.condition) or v.condition < 0 or v.condition > 1 then return nil, 'bad_listing' end
  local out = { model = v.model, name = v.name, price = math.floor(v.price),
    km = math.floor(v.km), condition = v.condition }
  if type(v.specs) == 'table' then
    out.specs = {}
    local allowed = { power = true, powerKw = true, weightKg = true, torqueNm = true,
      topSpeedKph = true, seats = true, drivetrain = true, year = true }
    for k, x in pairs(v.specs) do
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

-- Deep copy containing only plain JSON-safe data: tables with string/number keys and
-- boolean/number/string leaves. Functions, userdata, threads, cycles and other keys are dropped.
function P.sanitize(v, seen)
  local t = type(v)
  if t == 'nil' or t == 'boolean' or t == 'number' or t == 'string' then return v end
  if t ~= 'table' then return nil end
  seen = seen or {}
  if seen[v] then return nil end
  seen[v] = true
  local out = {}
  for k, val in pairs(v) do
    local kt = type(k)
    if kt == 'string' or kt == 'number' then
      local c = P.sanitize(val, seen)
      if c ~= nil then out[k] = c end
    end
  end
  seen[v] = nil
  return out
end

local function validPoint(p)
  return type(p) == 'table' and type(p.g) == 'table' and type(p.g[1]) == 'number' and type(p.g[2]) == 'number'
end

-- Builds the shared board descriptor for a local courier, trucking, tow or taxi offer.
function P.descriptor(mode, job)
  if type(job) ~= 'table' then return nil, 'bad_job' end
  if mode ~= 'courier' and mode ~= 'trucking' and mode ~= 'taxi' then return nil, 'bad_job' end
  if not validPoint(job.from) or not validPoint(job.to) then return nil, 'bad_job' end
  -- a company shift and a haul on the publisher's own trailer pool only work for the player they belong to
  if job.companyShift or (type(job.haul) == 'table' and job.haul.pool) then return nil, 'unsupported' end
  local clean = P.sanitize(job)
  clean.coop = nil
  clean.paymentId = nil
  clean.startedAt = nil
  -- A published tow job carries no borrowed-trailer legs: those depend on the claimer's own trailer and position, and
  -- takeJob adds them for each claimer (leader or convoy joiner). tow.borrow keeps the pre-borrow numbers in tow.base.
  if type(clean.tow) == 'table' and clean.tow.borrow then
    local base = type(clean.tow.base) == 'table' and clean.tow.base or nil
    if base then
      clean.pay = tonumber(base.pay) or clean.pay
      clean.minutes = tonumber(base.minutes) or clean.minutes
      clean.pickupKm = tonumber(base.pickupKm)
    elseif towRules.CLASSES[clean.tow.class] then
      local km = tonumber(clean.km) or 0
      clean.pay = towRules.pay(clean.tow.class, km)
      clean.minutes = towRules.minutes(clean.tow.class, km, 0)
      clean.pickupKm = nil
    end
    clean.tow.borrow, clean.tow.stage, clean.tow.base, clean.borrowKm = nil, nil, nil, nil
  end
  local title = tostring(clean.cargoName or clean.cargo or 'Job')
  local kind, convoyable, reqs
  if type(job.taxi) == 'table' then
    if mode ~= 'taxi' then return nil, 'bad_job' end
    -- a taxi ride is driven solo: the claimer needs a taxi and enough seats, and no convoy is opened
    local people = tonumber(job.taxi.people) or 1
    kind, convoyable = 'taxi', false
    reqs = 'Taxi, ' .. tostring(math.floor(people)) .. (people == 1 and ' seat' or ' seats')
  elseif type(job.tow) == 'table' then
    local class = job.tow.class
    kind, convoyable = 'tow', true
    if class == 'small' then reqs = 'Tow hitch, small car trailer'
    elseif class == 'heavy' then reqs = 'Tractor, flatbed'
    else reqs = 'Tow hitch' end
  elseif mode == 'taxi' then
    return nil, 'bad_job'
  elseif mode == 'courier' then
    kind, convoyable, reqs = 'courier', true, 'Any car'
  else
    kind, convoyable = 'trucking', true
    reqs = 'Truck' .. (clean.trailer and (' / ' .. tostring(clean.trailer)) or '')
  end
  return {
    kind = kind,
    convoyable = convoyable,
    summary = {
      title = title,
      cargoLabel = tostring(clean.cargoName or clean.cargo or ''),
      from = { lat = clean.from.g[1], lon = clean.from.g[2], name = tostring(clean.from.n or '') },
      to = { lat = clean.to.g[1], lon = clean.to.g[2], name = tostring(clean.to.n or '') },
      pay = tonumber(clean.pay) or 0,
      distanceKm = tonumber(clean.km) or 0,
      requirements = reqs,
    },
    job = clean,
  }
end

-- Turns the job payload received from the board into a fresh local job for takeJob.
function P.claimJob(boardId, job, convoyId)
  if type(job) ~= 'table' then return nil end
  local copy = P.sanitize(job)
  if not copy or not validPoint(copy.from) or not validPoint(copy.to) then return nil end
  copy.id = tostring(copy.id or 'coop') .. ':coop:' .. tostring(boardId)
  copy.coop = { boardId = tostring(boardId) }
  if convoyId ~= nil then copy.coop.convoyId = tostring(convoyId) end
  copy.paymentId = nil
  copy.startedAt = nil
  return copy
end

-- Turns the convoy leader's job payload into a fresh local job for a joining player.
function P.joinJob(convoyId, job)
  if type(job) ~= 'table' then return nil end
  local copy = P.sanitize(job)
  if not copy or not validPoint(copy.from) or not validPoint(copy.to) then return nil end
  copy.id = tostring(copy.id or 'coop') .. ':convoy:' .. tostring(convoyId)
  copy.coop = { convoyId = tostring(convoyId) }
  copy.paymentId = nil
  copy.startedAt = nil
  return copy
end

-- Builds this member's local Cargo Earth projection from the server's one canonical shared job.
function P.sharedJobCopy(jobId, snapshot, memberKey)
  if jobId == nil or type(snapshot) ~= 'table' or type(snapshot.job) ~= 'table'
    or type(snapshot.members) ~= 'table' or type(snapshot.stage) ~= 'string'
    or type(snapshot.rev) ~= 'number' then return nil end
  local member
  for _, candidate in ipairs(snapshot.members) do
    if type(candidate) == 'table' and candidate.key == memberKey then member = candidate; break end
  end
  if not member or (member.status ~= 'joined' and member.status ~= 'offline') then return nil end
  local copy = P.sanitize(snapshot.job)
  if not copy or not validPoint(copy.from) or not validPoint(copy.to) then return nil end
  local id = tostring(jobId)
  copy.id = 'shared:' .. id
  copy.paymentId, copy.startedAt = nil, nil
  copy.coop = { sharedJobId = id, role = tostring(member.role or 'crew'),
    stage = snapshot.stage, rev = snapshot.rev }
  return copy
end

return P
