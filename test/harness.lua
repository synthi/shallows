local CORE, PROJ = arg[1], arg[2]
math.pow = math.pow or function(a, b) return a ^ b end
math.log10 = math.log10 or function(x) return math.log(x, 10) end
_norns = { get_time = function() return 1, 0 end }
audio = { level_monitor = function(l) MON = l end }
package.path = CORE .. '/lua/?.lua;' .. CORE .. '/lua/lib/?.lua;' .. CORE .. '/lua/core/?.lua;' .. package.path
util = require 'lib/util'
tab = require 'lib/tabutil'
controlspec = require 'core/controlspec'
_menu = { binarystates = { triggered = {}, on = {} }, rebuild_params = function() end }
-- a fresh data dir per run (arg[3], from run_tests.sh), so no old session file leaks in
local DATA = arg[3] or (os.tmpname() .. '.d/')
os.execute('rm -rf "' .. DATA .. '" && mkdir -p "' .. DATA .. '"')
norns = { state = { data = DATA, mix = { monitor = -6 } }, pmap = { data = {} } }
local ParamSet = require 'core/paramset'
params = ParamSet.new()
local sent = {}
engine = setmetatable({}, { __index = function(_, k) return function(...) sent[k] = {...} end end })
local nprim = 0
screen = setmetatable({
  level = function(l) assert(math.type(l) == 'integer' and l >= 0 and l <= 15, 'bad level ' .. tostring(l)) end,
}, { __index = function(_, k) return function(...) nprim = nprim + 1
  for _, v in ipairs({...}) do if type(v) == 'number' then assert(v == v, 'NaN to screen.' .. k) end end end end })
local polls = {}
poll = { set = function(name, cb) local p = { cb = cb, start = function() end, stop = function() end }; polls[name] = p; return p end }
local clocks = {}
clock = { run = function(f) clocks[#clocks + 1] = f; return #clocks end, cancel = function() end, sleep = function() end }
function include(p) return dofile(PROJ .. '/' .. p .. '.lua') end
-- pretend the fx mod is enabled so the FX SENDS params get created
package.loaded['core/mods'] = { is_loaded = function(n) return n == 'fx' end }
dofile(PROJ .. '/shallows.lua')
assert(engine_name == nil)
params = ParamSet.new()   -- a fresh param set per script load, like norns
init(); assert(MON == 0, 'monitor not muted')
for _, n in ipairs{'rate','damp','depth','lpg','mix','volume','time','floor','input','noise','stereo','bypass'} do
  assert(sent[n], 'engine.' .. n .. ' not banged')
end
assert(not sent.kick, 'kick fired on bang')
assert(sent.send_a and sent.send_b and sent.send_a[1] == 0, 'fx sends not banged at 0')
params:set('shallows_send_a', 0.5); assert(sent.send_a[1] == 0.5)
print('OK fx sends', params:string('shallows_send_a'))
-- simulate frames: grab tick/redraw through the ui clock body is an infinite loop; call globals instead
local t = 0
local function frames(n)
  for i = 1, n do
    t = t + 1
    polls.shallows_mod_l.cb(math.sin(t * 0.05)); polls.shallows_mod_r.cb(math.cos(t * 0.03))
    polls.shallows_open.cb((t % 60) / 60)
    if t % 7 == 0 then polls.shallows_step.cb(math.random() * 2 - 1) else polls.shallows_step.cb(nil and 0 or (last or 0)) end
    redraw()
  end
end
-- tick is local; drive via redraw only plus encoder/key paths
frames(50)
for e = 1, 3 do for p = 1, 3 do enc(1, p == 1 and -5 or 1); for d = 1, 120 do enc(2, 1); enc(3, 1); redraw() end; for d = 1, 240 do enc(2, -1); enc(3, -1); redraw() end end end
key(2, 1); key(2, 0); assert(sent.kick, 'kick not sent')
key(3, 1); assert(params:get('shallows_bypass') == 1); frames(10); key(3, 1); assert(params:get('shallows_bypass') == 0)
params:set('shallows_stereo', 1); frames(5)
params:set('shallows_stereo', 3); frames(5); assert(sent.stereo[1] == 2, 'mono > wide should send stereo 2'); assert(params:string('shallows_stereo') == 'mono > wide')
print('OK field modes', params:string('shallows_stereo'))
for _, id in ipairs{'shallows_rate','shallows_damp','shallows_depth','shallows_lpg','shallows_mix','shallows_volume','shallows_time','shallows_floor','shallows_noise','shallows_input'} do
  print(id, params:string(id))
end
cleanup()
print('OK prims', nprim)
clock.sleep = coroutine.yield
params = ParamSet.new()   -- a fresh param set per script load, like norns
init(); assert(MON == 0, 'monitor not muted')
local co = coroutine.wrap(clocks[#clocks])
for i = 1, 600 do
  polls.shallows_mod_l.cb(math.sin(i * 0.05)); polls.shallows_mod_r.cb(-1)
  polls.shallows_open.cb(1)
  polls.shallows_step.cb(i % 3 == 0 and math.random() * 2 - 1 or 0.5)
  if i == 300 then key(3, 1) end
  if i == 400 then key(3, 1); key(2, 1) end
  co()
end
print('OK clock frames, monitor muted while running', MON)
params:set('shallows_rate', 7); params:set('shallows_stereo', 3); params:set('shallows_bypass', 1)
cleanup()
assert(MON and MON > 0, 'monitor not restored'); print('OK monitor restored', MON)

-- session: a fresh script instance restores the settings, with bypass forced off
assert(util.file_exists(DATA .. 'session.pset'), 'session not written')
params = ParamSet.new(); sent = {}
dofile(PROJ .. '/shallows.lua')
init()
assert(math.abs(params:get('shallows_rate') - 7) < 0.01, 'rate not restored: ' .. params:get('shallows_rate'))
assert(params:get('shallows_stereo') == 3, 'field not restored')
assert(params:get('shallows_bypass') == 0 and sent.bypass[1] == 0, 'bypass should start off')
assert(sent.stereo[1] == 2, 'restored values should reach the engine')
print('OK session restored', params:string('shallows_rate'), params:string('shallows_stereo'))
cleanup()

-- norns' own params are in the same paramset: the session neither saves nor restores them, not even
-- from a session file written before lib/session.lua, which has them
do
  local function launch(rev)
    params = ParamSet.new()
    params:add_control('rev_return_level', 'rev', controlspec.new(-math.huge, 18, 'db', 0, 0, 'dB'))
    params:add_number('system_number', 'system', 0, 10, 0)
    params:set('rev_return_level', rev); params:set('system_number', 3)
    dofile(PROJ .. '/shallows.lua')
    init()
  end
  local FILE = DATA .. 'session.pset'
  launch(-6)
  params:set('shallows_volume', -3)
  local vol = params:get('shallows_volume')
  cleanup()
  local text = io.open(FILE):read('a')
  assert(text:find('"shallows_volume"', 1, true), 'the script\'s own params should be saved')
  assert(not text:find('rev_return_level', 1, true) and not text:find('system_number', 1, true), 'system params saved')
  local fd = io.open(FILE, 'a'); fd:write('"rev_return_level": -6\n"system_number": 9\n"gone": 1\n'); fd:close()
  launch(-20)
  assert(math.abs(params:get('rev_return_level') + 20) < 0.01, 'the session moved the reverb: ' .. params:get('rev_return_level'))
  assert(params:get('system_number') == 3, 'the session moved a system param')
  assert(math.abs(params:get('shallows_volume') - vol) < 0.01, 'volume not restored')
  cleanup()
  print('OK session leaves the system params alone')
end
