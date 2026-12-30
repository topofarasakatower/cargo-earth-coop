local keys = {'extensions', 'FS', 'core_camera', 'getPlayerVehicle', 'MatrixF', 'vec3'}
local saved, loaded = {}, {}
for _, k in ipairs(keys) do saved[k] = rawget(_G, k) end
for _, k in ipairs({'cargoEarth/ambientTraffic', 'ghosttraffic/brain', 'ghosttraffic/roads', 'ghosttraffic/bake'}) do
  loaded[k] = package.loaded[k]
end
local function matrix(columns)
  return {getColumn = function(_, i) return columns[i] end,
    setColumn = function(_, i, v) columns[i] = v end}
end
MatrixF = function() return matrix({}) end
vec3 = function(x, y, z) return {x = x, y = y, z = z} end
local pos, made = {x = 0, y = 0, z = 0}, 0
core_camera = {getPosition = function() return pos end, getForward = function() return {x = 0, y = 1} end}
getPlayerVehicle = function() return nil end
extensions = {ghostTraffic = {opts = {enabled = false}, stats = function() return {state = 'off'} end}}
FS = {findFiles = function() return {'/vehicles/simple_traffic/car.pc'} end}
local B = {cfgs = {}, ghosts = {}}
B.place = function() end
B.addConfig = function(c) c.pool, c.objs = {}, 0; B.cfgs[#B.cfgs + 1] = c end
B.makeObject = function(c)
  made = made + 1
  local o = {instanceColor = '1 1 1 1', instanceColor1 = '1 1 1 1', instanceColor2 = '1 1 1 1',
    setTransform = function(self, m) self.matrix = m end, getTransform = function(self) return self.matrix end,
    setHidden = function(self, h) self.hidden = h end, delete = function() end}
  c.pool[#c.pool + 1] = o; c.objs = c.objs + 1
  return o
end
B.destroyObjects = function() B.ghosts = {}; for _, c in ipairs(B.cfgs) do c.pool, c.objs = {}, 0 end end
B.removeGhost = function(i)
  local g = table.remove(B.ghosts, i); g.obj:setHidden(true); g.c.pool[#g.c.pool + 1] = g.obj
end
for _, name in ipairs({'update', 'populate', 'cull', 'cullInside', 'cullNearReals', 'setNight', 'convertStep'}) do
  B[name] = function() error('followers must never simulate') end
end
package.loaded['cargoEarth/ambientTraffic'] = nil
package.loaded['ghosttraffic/brain'] = B
package.loaded['ghosttraffic/roads'] = {build = function() return true end}
package.loaded['ghosttraffic/bake'] = {cached = function() return {} end, paintMaterial = function() return true end}
local A = require('cargoEarth/ambientTraffic')
A.start()
local earth = {
  toGeo = function(x, y, z) return x/100000, y/100000, z end,
  toGame = function(lat, lon, h) return lat*100000 + 10, lon*100000 + 20, h end
}
local row = {id = 4, model = 'car', p = {.001, .001, 3}, a = {.0011, .001, 3}, b = {.001, .0011, 3},
  colors = {'1 0 0 1', '0 1 0 1', '0 0 1 1'}}
A.render({row}, earth, .1)
assert(#B.ghosts == 1 and made == 1)
local g = B.ghosts[1]
assert(g.obj.matrix:getColumn(3).x == 110 and g.obj.matrix:getColumn(3).y == 120,
  'same geodetic position maps into the receiving Earth anchor')
assert(g.obj.instanceColor == row.colors[1] and not g.obj.hidden)
g.uid = row.id
local captured = A.capture(earth)
assert(captured[1].id == 4 and captured[1].model == 'car' and captured[1].colors[1] == row.colors[1])
assert(math.abs(captured[1].p[1] - .0011) < 1e-10)
-- Native simulation advances even when source-camera culling skips object transforms.
g.x, g.y, g.z = 160, 120, 3
B.place = function(v, dt, force, _, _, _, noXform)
  assert(dt == 0 and not force and not noXform, 'capture refreshes rendering without advancing simulation')
  v.obj.matrix:setColumn(3, vec3(v.x, v.y, v.z))
end
captured = A.capture(earth)
assert(math.abs(captured[1].p[1] - .0016) < 1e-10, 'off-screen source capture uses the current simulated pose')
local invalid = {id = 4, model = 'car', p = row.p, a = row.p, b = row.p, colors = row.colors}
assert(pcall(A.render, {invalid}, earth, .1), 'bad orientation cannot tear down a healthy follower')
assert(#B.ghosts == 1, 'bad frame preserves existing visuals')
local moved = {id = 4, model = 'car', p = {.002, .001, 3}, a = {.0021, .001, 3}, b = {.002, .0011, 3}, colors = row.colors}
A.render({moved}, earth, .1)
assert(g.obj.matrix:getColumn(3).x > 110 and g.obj.matrix:getColumn(3).x < 210, 'movement interpolated, not snapped')
A.render({}, earth, .1)
assert(#B.ghosts == 0, 'full-frame absence despawns authoritatively')
local many = {}
for i = 1, 20 do many[i] = {id = i, model = 'car', p = row.p, a = row.a, b = row.b, colors = row.colors} end
local before = made
A.render(many, earth, .1)
assert(made - before <= 3 and #B.ghosts <= 3, 'bounded follower creation')
pos = {x = 10000, y = 10000, z = 0}
A.render(many, earth, .1)
assert(#B.ghosts == 0, 'far-away subscriber gets no unrelated replacement')
pos = {x = 0, y = 0, z = 0}
row.model = 'missing'
local ok, err = pcall(A.render, {row}, earth, .1)
assert(not ok and tostring(err):find('cache'), 'missing matching models fail clearly')
A.stop()
for k, v in pairs(loaded) do package.loaded[k] = v end
package.loaded['cargoEarth/ambientTraffic'] = loaded['cargoEarth/ambientTraffic']
for _, k in ipairs(keys) do rawset(_G, k, saved[k]) end
print('Traffic renderer: Earth frame, identity, paint, interpolation, despawn, budget and missing cache verified')
