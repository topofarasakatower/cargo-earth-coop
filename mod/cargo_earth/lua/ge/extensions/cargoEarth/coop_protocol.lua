-- Cargo Earth Co-op: pure helpers for turning a local offer into a shared board descriptor.
local towRules = require('cargoEarth/tow')
local P = {}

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

return P
