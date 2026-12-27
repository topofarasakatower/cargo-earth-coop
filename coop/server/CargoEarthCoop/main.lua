-- CargoEarthCoop: shared dispatch board for Cargo Earth co-op (BeamMP server plugin, Lua 5.3).
-- Single file on purpose: copy it to <BeamMP server>/Resources/Server/CargoEarthCoop/main.lua.
-- The server holds only coordination state (offers, claims); every player's career stays local.
local CE = {}
CE.config = {
  proto = 1, addon = '0.15.0-coop.1',
  offerTtlSeconds = 600, claimOfflineTtlSeconds = 1800, sweepIntervalMs = 5000,
  maxOffersPerPublisher = 30, maxPublishBytes = 65536,
  stateFile = 'Resources/Server/CargoEarthCoop/data/state.json',
}

function CE.newState(serverId)
  return { schema = 1, serverId = serverId or 'srv', rev = 0, seq = 0, offers = {} }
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

local function removeAt(st, i)
  table.remove(st.offers, i)
  st.rev = st.rev + 1
end

function CE.claim(st, key, name, boardId, now, cfg)
  local i, o = findOffer(st, boardId)
  if not o then return nil, 'gone' end
  if o.state == 'claimed' then
    if o.claimedBy == key then return true, o.job end
    return nil, 'taken'
  end
  if now > o.expiresAt then removeAt(st, i); return nil, 'expired' end
  o.state, o.claimedBy, o.claimedByName, o.claimedAt = 'claimed', key, name, now
  st.rev = st.rev + 1
  return true, o.job
end

function CE.close(st, key, boardId, outcome, now, cfg)
  local i, o = findOffer(st, boardId)
  if not o then return true end
  if o.claimedBy ~= key then return nil, 'not_yours' end
  if outcome == 'canceled' then
    o.state, o.claimedBy, o.claimedByName, o.claimedAt = 'open', nil, nil, nil
    o.expiresAt = now + cfg.offerTtlSeconds
    st.rev = st.rev + 1
    return true
  end
  removeAt(st, i)
  return true
end

function CE.sweep(st, now, cfg, offlineSince)
  offlineSince = offlineSince or {}
  local changed = false
  for i = #st.offers, 1, -1 do
    local o = st.offers[i]
    local drop = false
    if o.state == 'open' then
      drop = now > o.expiresAt
    else
      local off = offlineSince[o.claimedBy]
      drop = off ~= nil and (now - off) >= cfg.claimOfflineTtlSeconds
    end
    if drop then table.remove(st.offers, i); st.rev = st.rev + 1; changed = true end
  end
  return changed
end

function CE.validState(st)
  return type(st) == 'table' and st.schema == 1 and type(st.serverId) == 'string'
    and type(st.rev) == 'number' and type(st.seq) == 'number' and type(st.offers) == 'table'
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

_G.CE = CE
if rawget(_G, 'MP') and rawget(_G, 'MP').RegisterEvent and rawget(_G, 'Util') then
  -- CE.install(MP, Util) is added with the BeamMP wiring task
end
return CE
