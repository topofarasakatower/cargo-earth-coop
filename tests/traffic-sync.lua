local CE = require('main')
local now, sent = 100, {}
local rt = CE.newRuntime({now = function() return now end, mp = {
  TriggerClientEvent = function(pid, event, msg) sent[#sent + 1] = {pid = pid, event = event, msg = msg} end
}, util = {JsonEncode = function(v) return v end}})
rt.sessions = {['1'] = {pid = 1}, ['2'] = {pid = 2}, ['3'] = {pid = 3}}
local function last(pid, event)
  for i = #sent, 1, -1 do if sent[i].pid == pid and sent[i].event == event then return sent[i].msg end end
end
rt:onTrafficJoin(9, {enabled = true})
assert(#sent == 0, 'unauthenticated traffic subscription refused')
rt:onTrafficJoin(1, {enabled = true})
local role = last(1, 'ceCoopTrafficRole')
assert(role.leader == true and role.epoch > 0)
rt:onTrafficJoin(2, {enabled = true})
assert(last(2, 'ceCoopTrafficRole').leader == false)
local row = {id = 7, model = 'sedan', p = {54, 25, 100}, a = {54, 25.0001, 100}, b = {54.0001, 25, 100},
  colors = {'1 1 1 1', '1 1 1 1', '1 1 1 1'}}
local function frame(seq) return {token = role.token, epoch = role.epoch, seq = seq, cars = {row}} end
rt:onTrafficFrame(2, frame(1))
assert(not last(2, 'ceCoopTrafficFrame'), 'follower cannot publish')
rt:onTrafficFrame(1, frame(1))
assert(last(2, 'ceCoopTrafficFrame').cars[1].id == 7)
local accepted = last(2, 'ceCoopTrafficFrame')
rt:onTrafficFrame(1, frame(1))
assert(last(2, 'ceCoopTrafficFrame') == accepted, 'duplicate sequence ignored')
row.p[1] = 0/0
rt:onTrafficFrame(1, frame(2))
assert(last(2, 'ceCoopTrafficFrame') == accepted, 'nonfinite coordinates refused')
row.p[1] = 54
row.model = '../unsafe'
rt:onTrafficFrame(1, frame(2))
assert(last(2, 'ceCoopTrafficFrame') == accepted)
row.model = 'sedan'
local goodA, goodB = row.a, row.b
row.a, row.b = row.p, row.p
rt:onTrafficFrame(1, frame(2))
assert(last(2, 'ceCoopTrafficFrame') == accepted, 'zero-length orientation must not reach followers')
row.a, row.b = goodA, goodA
rt:onTrafficFrame(1, frame(2))
assert(last(2, 'ceCoopTrafficFrame') == accepted, 'collinear orientation must not reach followers')
row.a, row.b = goodA, goodB
for i = 2, 20 do rt:onTrafficFrame(1, frame(i)) end
assert(last(2, 'ceCoopTrafficFrame').seq <= 5, 'server bounds frame rate')
rt:onTrafficJoin(3, {enabled = true})
assert(last(3, 'ceCoopTrafficFrame').cars[1].id == 7, 'late join gets full current frame')
rt:onTrafficJoin(1, {enabled = false})
assert(last(2, 'ceCoopTrafficRole').leader and last(2, 'ceCoopTrafficRole').epoch > role.epoch)
local nextRole = last(2, 'ceCoopTrafficRole')
rt:onTrafficFrame(1, frame(50))
assert(last(2, 'ceCoopTrafficRole') == nextRole, 'old leader cannot revive old stream')
now = 107
rt:sweepTraffic()
rt:onTrafficJoin(3, {enabled = true})
assert(last(3, 'ceCoopTrafficRole').leader, 'expired leases elect a new live subscriber')
print('Traffic sync server: authority, sanitized frames, rate, late join and lease election verified')

local Sync = require('cargoEarth/trafficSync')
-- Real relay, two independent transport instances, no BeamNG/network required.
now, sent = 200, {}
rt.traffic = nil
local connections, simulated, received, cleared = {}, {}, {}, {}
for pid = 1, 2 do
  local id = pid
  connections[id] = Sync.new({
    send = function(event, msg)
      if event == 'ceCoopTrafficJoin' then rt:onTrafficJoin(id, msg) else rt:onTrafficFrame(id, msg) end
    end,
    clear = function() cleared[id] = (cleared[id] or 0) + 1 end,
    simulate = function() simulated[id] = (simulated[id] or 0) + 1 end,
    capture = function() return {row} end,
    render = function(rows) received[id] = rows end,
  })
end
local cursor = 1
local function pump()
  while cursor <= #sent do
    local v = sent[cursor]; cursor = cursor + 1
    if connections[v.pid] then connections[v.pid]:receive(v.event, v.msg) end
  end
end
local connection = {token = rt:trafficState().token}
connections[1]:tick(.4, .4, connection); pump()
connections[2]:tick(.4, .4, connection); pump()
connections[1]:tick(.4, .4, connection); pump()
connections[2]:tick(.4, .4, connection)
assert(simulated[1] and not simulated[2], 'only elected source simulates')
assert(received[2][1].id == row.id, 'follower receives the source IDs and geodetic transforms')
local validA, validB = row.a, row.b
row.a, row.b = row.p, row.p
rt:onTrafficFrame(1, {token = connection.token, epoch = rt.traffic.epoch, seq = 100, cars = {row}})
row.a, row.b = validA, validB
pump()
connections[2]:tick(.1, .1, connection)
assert(connections[2]:status() == 'follower' and received[2][1].id == row.id,
  'malformed source frame cannot disable an established follower')
local old = last(2, 'ceCoopTrafficFrame')
connections[2]:receive('ceCoopTrafficFrame', {token = old.token, epoch = old.epoch - 1, seq = 999, cars = {}})
connections[2]:tick(.1, .1, connection)
assert(received[2][1].id == row.id, 'obsolete epoch cannot despawn current ghosts')
connections[2]:tick(4, 0, connection)
assert(#received[2] == 0, 'stale frames hidden, never independently simulated')
connections[1]:stop(); pump()
connections[2]:tick(.4, .4, connection); pump()
assert(simulated[2], 'remaining client assumes newly elected source')
connections[2]:tick(.4, .4, nil)
assert(connections[2]:status() == 'waiting', 'no local fallback on lost server capability')
connections[2]:stop()
print('Traffic sync loopback: two clients, same IDs, sole simulator, epochs, staleness and failover verified')
