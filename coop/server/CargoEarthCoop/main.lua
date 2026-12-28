-- CargoEarthCoop: shared dispatch board for Cargo Earth co-op (BeamMP server plugin, Lua 5.3).
-- Single file on purpose: copy it to <BeamMP server>/Resources/Server/CargoEarthCoop/main.lua.
-- The server holds only coordination state (offers, claims); every player's career stays local.
local CE = {}
CE.config = {
  proto = 1, addon = '0.15.0-coop.2',
  offerTtlSeconds = 600, claimOfflineTtlSeconds = 1800, sweepIntervalMs = 5000,
  maxOffersPerPublisher = 30, maxPublishBytes = 65536,
  convoyTtlSeconds = 7200, maxConvoySize = 4, maxConvoys = 32, announce = true,
  stateFile = 'Resources/Server/CargoEarthCoop/data/state.json',
}

function CE.newState(serverId)
  return { schema = 1, serverId = serverId or 'srv', rev = 0, seq = 0, convoySeq = 0, offers = {}, convoys = {} }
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
end

-- Sessions are keyed by the pid as text so a numeric pid in one event and its string form in another still match.
local function pidKey(pid) return tostring(pid) end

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
  if CE.convoyReconnect(self.state, key, self.nowFn()) then self:persist() end
  local st = self.state
  self:send(pid, 'ceCoopWelcome', { proto = cfg.proto, serverId = st.serverId, playerKey = key,
    rev = st.rev, board = CE.summaryView(st), convoys = CE.convoyView(st), online = self:onlineList(),
    config = { offerTtlSeconds = cfg.offerTtlSeconds, maxOffersPerPublisher = cfg.maxOffersPerPublisher,
      convoyTtlSeconds = cfg.convoyTtlSeconds, maxConvoySize = cfg.maxConvoySize } })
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
  local pk = pidKey(pid)
  local s = self.sessions[pk]; if not s then return end
  self.sessions[pk] = nil
  if not self:hasSessionKey(s.key) then
    local now = self.nowFn()
    self.offlineSince[s.key] = now
    if CE.convoyDisconnect(self.state, s.key, now) then self:persist() end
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

function CE.runtime:onSweep()
  local before = self:convoyTitles()
  if CE.sweep(self.state, self.nowFn(), self.config, self.offlineSince) then
    self:persist()
    self:announceEnded(before)
    self:broadcastBoard()
  end
end

local active = nil

function CE_onHello(pid, data) if active then active:onHello(pid, data) end end
function CE_onBoardPublish(pid, data) if active then active:onBoardPublish(pid, data) end end
function CE_onBoardClaim(pid, data) if active then active:onBoardClaim(pid, data) end end
function CE_onBoardClose(pid, data) if active then active:onBoardClose(pid, data) end end
function CE_onConvoyJoin(pid, data) if active then active:onConvoyJoin(pid, data) end end
function CE_onConvoyUpdate(pid, data) if active then active:onConvoyUpdate(pid, data) end end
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
  MP.RegisterEvent('ceCoopBoardPublish', 'CE_onBoardPublish')
  MP.RegisterEvent('ceCoopBoardClaim', 'CE_onBoardClaim')
  MP.RegisterEvent('ceCoopBoardClose', 'CE_onBoardClose')
  MP.RegisterEvent('ceCoopConvoyJoin', 'CE_onConvoyJoin')
  MP.RegisterEvent('ceCoopConvoyUpdate', 'CE_onConvoyUpdate')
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
