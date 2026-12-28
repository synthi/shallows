-- shallows
-- k-field modulator:
-- random, non-cyclical
-- vibrato / chorus / flange
-- with an envelope lowpass gate
--
-- v1.0.0
--
-- E1: page
-- E2/E3: the two lit knobs
-- K2: disturb the water
-- K3: bypass
--
-- more in PARAMS > INSIDE
--
-- do not dive.

engine.name = 'Shallows'

local shallows = include('lib/shallows_engine')
local session = include('lib/session')

-- layout
local W = 128
local HORIZON = 27        -- resting waterline
local BOTTOM = 50         -- pool floor (knob strip below)
local KNOB_Y = 57
local MOON_X, MOON_Y, MOON_R = 104, 11, 6
local FPS = 30

local PAGES = { { 1, 2 }, { 3, 4 }, { 5, 6 } }
local page = 1
local touched = { 0, 0, 0, 0, 0, 0 }   -- util.time() of last turn per panel control

-- visual state fed by engine polls
local vis = { mod_l = 0, mod_r = 0, step = 0, open = 0 }
local glow = 0                          -- smoothed `open` for the moon: fast rise, slow fall
local last_step = nil
-- waterline: a slow tide of the (left) field, 'now' at the right edge, drifting right to left
local hist = {}                         -- ring of W samples
local head = 1                          -- ring buffer write position (newest sample)
local TIDE_FRAMES = 3                   -- frames per pixel of travel: 6 px/s, ~21 s across
local acc, acc_n = 0, 0                 -- running average for the sample being written
local ripples = {}
local stars = {}
local frame = 0

local ui_clock
local polls = {}

-- session: every setting of the script is saved on exit and restored on the next start, in its own
-- file; norns' own params (reverb, compressor...) aren't (lib/session.lua)
-- (not a numbered PSET, and it doesn't touch the PSET menu's "last" pointer)
local function session_file() return norns.state.data .. 'session.pset' end
local session_ready = false   -- only save after a complete init

-------------------------------------------------------------------------------
-- helpers

local function bypassed() return params:get('shallows_bypass') == 1 end

local function spawn_ripple(x, strength)
  if #ripples >= 14 then table.remove(ripples, 1) end
  table.insert(ripples, {
    x = x,
    y = math.random(HORIZON + 7, BOTTOM - 5),
    r = 1,
    life = 0.5 + 0.5 * strength,
  })
end
-- surface height at screen column x (W-1 = now, 0 = oldest)
local function surface(x, amp)
  local age = W - 1 - x                 -- right edge is now, left edge is oldest
  local v = hist[(head - 1 - age) % W + 1] or 0
  return HORIZON + v * amp
end

local function surface_amp()
  if bypassed() then return 0 end
  return 1 + 9 * params:get('shallows_depth')
end

-------------------------------------------------------------------------------
-- frame update (runs at FPS, independent of drawing)

local function tick()
  frame = frame + 1
  local b = bypassed()
  -- tide: the newest sample (right edge) is a live running average, refreshed every frame;
  -- every TIDE_FRAMES it's committed and the history moves one pixel left
  if acc_n >= TIDE_FRAMES then
    head = head % W + 1
    acc, acc_n = 0, 0
  end
  acc = acc + (b and 0 or vis.mod_l)
  acc_n = acc_n + 1
  hist[head] = acc / acc_n

  -- moonlight: jumps up with the gate, fades over ~1/3 s, so short notes still register
  local target = b and 0 or vis.open
  glow = target > glow and target or glow * 0.9

  -- ripples spread faster when the field is nervous (low damp)
  local damp = params:get('shallows_damp')
  local speed = util.clamp(0.35 + 0.25 / (damp + 0.15), 0.4, 2.0)
  for i = #ripples, 1, -1 do
    local rp = ripples[i]
    rp.r = rp.r + speed
    rp.life = rp.life - 0.022
    if rp.life <= 0 then table.remove(ripples, i) end
  end
end

-------------------------------------------------------------------------------
-- drawing

-- cairo's arc joins the pen's last position (e.g. the end of some text) to the
-- circle with a straight line; start the pen on the circle so nothing stray is drawn
local function circle(x, y, r)
  screen.move(x + r, y)
  screen.circle(x, y, r)
end

local function ellipse(cx, cy, rx, ry)
  local n = 18
  for i = 0, n do
    local a = i / n * 2 * math.pi
    local x, y = cx + math.cos(a) * rx, cy + math.sin(a) * ry
    if i == 0 then screen.move(x, y) else screen.line(x, y) end
  end
  screen.stroke()
end

local function draw_sky(b)
  -- stars, gently twinkling
  for i, s in ipairs(stars) do
    local tw = ((frame + s.phase) % 90) < 4
    screen.level(tw and 6 or s.level)
    screen.pixel(s.x, s.y)
    screen.fill()
  end
  -- the moon brightens with the gate (dim, never dark, between notes); bypassed it's an outline.
  -- the OLED compresses the top levels, so spend more of the range low (power < 1)
  circle(MOON_X, MOON_Y, MOON_R)
  if b then
    screen.level(4)
    screen.stroke()
  else
    -- resting brightness follows the LPG knob (nearly dark at 0), the gate adds the rest
    local rest = 1 + params:get('shallows_lpg') * 4
    screen.level(math.floor(math.min(15, rest + glow ^ 0.6 * (15 - rest)) + 0.5))
    screen.fill()
  end
end

local function draw_water(b)
  local amp = surface_amp()
  -- body of water: one filled polygon under the surface
  screen.level(1)
  screen.move(0, surface(0, amp))
  for x = 1, W - 1 do screen.line(x, surface(x, amp)) end
  screen.line(W, BOTTOM)
  screen.line(0, BOTTOM)
  screen.close()
  screen.fill()

  -- moon reflection: always on the water, from the waterline under the moon down to the floor.
  -- broken dashes sway with the field and shimmer; brighter as the gate opens
  local g = b and 0 or glow ^ 0.6
  local rest = b and 3 or 2 + params:get('shallows_lpg') * 2   -- dimmer at low LPG, never gone
  local y0 = math.floor(surface(MOON_X, amp)) + 2
  local span = BOTTOM - 2 - y0
  for y = y0, BOTTOM - 2, 3 do
    local fade = 1 - (y - y0) / math.max(span, 1) * 0.75
    local sway = (surface(MOON_X - (y - y0), amp) - HORIZON) * 0.6
      + math.sin(frame * 0.11 + y * 0.6) * (0.6 + g)
    local half = math.max(1, (MOON_R + 1) * fade + math.sin(frame * 0.07 + y) * 1.5)
    local lvl = math.floor((rest + g * (15 - rest)) * fade + 0.5)
    if lvl > 1 then
      screen.level(lvl)
      screen.move(MOON_X + sway - half, y)
      screen.line(MOON_X + sway + half, y)
      screen.stroke()
    end
  end

  -- ripples: each random step lands somewhere in the pool
  for _, rp in ipairs(ripples) do
    local lvl = math.floor(rp.life * 10 + 0.5)
    if lvl > 1 then
      screen.level(lvl)
      ellipse(rp.x, rp.y, rp.r, rp.r * 0.32)
    end
  end

  -- the surface itself
  screen.level(b and 5 or 13)
  screen.move(0, surface(0, amp))
  for x = 1, W - 1 do screen.line(x, surface(x, amp)) end
  screen.stroke()

  if b then
    screen.level(6)
    screen.move(W / 2, BOTTOM - 7)
    screen.text_center('do not dive')
  end
end

local function draw_text()
  local now = util.time()
  local pair = PAGES[page]
  for row, ctl in ipairs(pair) do
    local c = shallows.panel[ctl]
    local hot = (now - touched[ctl]) < 1.5
    local y = 7 + (row - 1) * 9
    screen.level(hot and 15 or 5)
    screen.move(1, y)
    screen.text(c.label)
    screen.level(hot and 15 or 3)
    screen.move(31, y)
    screen.text(params:string(c.id))
  end
end

local function draw_knobs(b)
  local lit = {}
  for _, i in ipairs(PAGES[page]) do lit[i] = true end
  for i, c in ipairs(shallows.panel) do
    local x = 11 + (i - 1) * 21
    local raw = params:get_raw(c.id)
    local a = math.pi * 0.75 + raw * math.pi * 1.5
    local on = lit[i]
    screen.level(on and (b and 6 or 12) or 2)
    circle(x, KNOB_Y, 4)
    screen.stroke()
    screen.level(on and 15 or 4)
    screen.move(x, KNOB_Y)
    screen.line(x + math.cos(a) * 4, KNOB_Y + math.sin(a) * 4)
    screen.stroke()
  end
  -- page marker under the lit pair
  local x0 = 11 + (PAGES[page][1] - 1) * 21
  screen.level(b and 3 or 6)
  screen.move(x0 - 4, 63)
  screen.line(x0 + 25, 63)
  screen.stroke()
end

function redraw()
  local b = bypassed()
  screen.clear()
  screen.aa(0)
  screen.line_width(1)
  draw_sky(b)
  draw_water(b)
  draw_text()
  draw_knobs(b)
  screen.update()
end

-------------------------------------------------------------------------------
-- input

function enc(n, d)
  if n == 1 then
    page = util.clamp(page + d, 1, #PAGES)
    local now = util.time()
    for _, i in ipairs(PAGES[page]) do touched[i] = now end
  elseif n == 2 or n == 3 then
    local ctl = PAGES[page][n - 1]
    params:delta(shallows.panel[ctl].id, d)
    touched[ctl] = util.time()
  end
end

function key(n, z)
  if z ~= 1 then return end
  if n == 2 and not bypassed() then
    params:set('shallows_kick', 1)
    spawn_ripple(math.random(12, W - 12), 1)
  elseif n == 3 then
    params:set('shallows_bypass', bypassed() and 0 or 1)
  end
end

-------------------------------------------------------------------------------
-- lifecycle

local function start_polls()
  local sinks = {
    shallows_mod_l = function(v) vis.mod_l = v end,
    shallows_mod_r = function(v) vis.mod_r = v end,
    shallows_open = function(v) vis.open = v end,
    shallows_step = function(v)
      if last_step and math.abs(v - last_step) > 1e-4 and not bypassed() then
        -- each step lands in the pool, left or right by its value
        spawn_ripple(8 + (v + 1) * 0.5 * (W - 16), math.abs(v - last_step) * 0.5)
      end
      last_step = v
      vis.step = v
    end,
  }
  for name, fn in pairs(sinks) do
    local p = poll.set(name, fn)
    if p then
      p.time = 1 / FPS
      p:start()
      table.insert(polls, p)
    else
      print('shallows: missing poll ' .. name)
    end
  end
end

function init()
  for i = 1, W do hist[i] = 0 end
  for i = 1, 14 do
    local x, y
    repeat
      x, y = math.random(66, W - 2), math.random(2, HORIZON - 9)
    until math.abs(x - MOON_X) > MOON_R + 4 or math.abs(y - MOON_Y) > MOON_R + 4
    stars[i] = { x = x, y = y, level = math.random(1, 3), phase = math.random(0, 89) }
  end

  session.track(shallows.add_params)
  -- startup policy: restore the last session if there is one, else defaults; then apply once.
  -- bypass always starts off, so the script never loads silently bypassed
  session.read(session_file())
  params:set('shallows_bypass', 0, true)
  params:bang()
  session_ready = true

  start_polls()
  ui_clock = clock.run(function()
    while true do
      clock.sleep(1 / FPS)
      tick()
      redraw()
    end
  end)
end

function cleanup()
  -- params still exist here (core resets them after cleanup); SLEEP runs this too
  if session_ready then session.write(session_file()) end
  if ui_clock then clock.cancel(ui_clock); ui_clock = nil end
  for _, p in ipairs(polls) do p:stop() end
  polls = {}
  -- core doesn't reset the input monitor between scripts: hand it back
  shallows.restore_monitor()
end
