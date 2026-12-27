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

_G.CE = CE
if rawget(_G, 'MP') and rawget(_G, 'MP').RegisterEvent and rawget(_G, 'Util') then
  -- CE.install(MP, Util) is added with the BeamMP wiring task
end
return CE
