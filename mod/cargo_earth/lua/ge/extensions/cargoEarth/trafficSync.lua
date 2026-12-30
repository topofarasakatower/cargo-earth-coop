-- One leased simulator, full-frame followers. Transport is independent of rendering.
local M = {}
function M.new(d)
  local s = {clock = 0, nextJoin = 0, nextFrame = 0, seq = 0, epoch = -1, needsClear = true}
  function s:status()
    if not self.token or self.clock - (self.roleAt or -100) >= 6 then return 'waiting' end
    return self.leader and 'source' or 'follower'
  end
  function s:receive(event, m)
    if type(m) ~= 'table' or not self.token or m.token ~= self.token
      or type(m.epoch) ~= 'number' or m.epoch % 1 ~= 0 or m.epoch < self.epoch then return end
    if event == 'ceCoopTrafficRole' and type(m.leader) == 'boolean' then
      if m.epoch ~= self.epoch then
        self.needsClear, self.latest, self.seq, self.receivedSeq = true, nil, 0, 0
      end
      self.epoch, self.leader, self.roleAt = m.epoch, m.leader, self.clock
    elseif event == 'ceCoopTrafficFrame' and m.epoch == self.epoch and not self.leader
      and type(m.seq) == 'number' and m.seq % 1 == 0 and m.seq > (self.receivedSeq or 0)
      and type(m.cars) == 'table' and #m.cars <= 150 then
      self.latest, self.frameAt, self.receivedSeq = m.cars, self.clock, m.seq
    end
  end
  function s:tick(dtReal, dtSim, connection)
    self.clock = self.clock + math.max(0, dtReal or 0)
    local token = connection and connection.token
    if token ~= self.token then
      self.token, self.epoch, self.leader, self.latest, self.roleAt = token, -1, nil, nil, nil
      self.needsClear, self.nextJoin = true, 0
    end
    if self.needsClear then d.clear(); self.needsClear = false end
    if token and self.clock >= self.nextJoin then
      self.nextJoin = self.clock + 2
      d.send('ceCoopTrafficJoin', {enabled = true})
    end
    local role = self:status()
    if role == 'source' then
      d.simulate(dtSim)
      if self.clock >= self.nextFrame then
        self.nextFrame, self.seq = self.clock + .4, self.seq + 1
        d.send('ceCoopTrafficFrame', {token = token, epoch = self.epoch, seq = self.seq, cars = d.capture()})
      end
    elseif role == 'follower' then
      d.render(self.latest and self.clock - self.frameAt < 3 and self.latest or {}, dtSim)
    else
      d.render({}, dtSim)
    end
  end
  function s:stop()
    if self.token then d.send('ceCoopTrafficJoin', {enabled = false}) end
    self.token, self.latest, self.roleAt, self.needsClear = nil, nil, nil, true
  end
  return s
end
return M
