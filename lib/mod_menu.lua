-- SYSTEM > MODS > SHALLOWS: a small panel for the fx mod effect (lib/mod.lua).
-- E2 picks a control, E3 changes it, K3 disturbs the water, K2 goes back. (E1 belongs to the
-- system menu.) It edits the real fx_shallows_* params, so PSETs and PMAP stay in step.
-- While the page is open it watches the effect (FxShallows.sc, "Watching"): SC sends
-- /fx_shallows/field modL modR step open 30 times a second, and each reading moves the pool, as on
-- the script's screen: the tide is the modulation, each random step lands as a ripple, the moon
-- brightens as the gate opens. No timer of its own: the readings pace the redraws, so the pool is
-- still when the effect isn't running (no slot, bypassed).

local mods = require 'core/mods'

-- what the effect's controls are called on the panel, in E2 order; knobs for all but the slot
local ITEMS = {
  { id = 'fx_shallows_slot', label = 'SLOT' },
  { id = 'fx_shallows_rate', label = 'RATE' },
  { id = 'fx_shallows_damp', label = 'DAMP' },
  { id = 'fx_shallows_depth', label = 'DEPTH' },
  { id = 'fx_shallows_lpg', label = 'LPG' },
  -- the slot's dry/wet: v1 frameworks (our add_slot) and the vehka/fx rack name it differently
  { ids = { 'fx_shallows_slot_drywet', 'fx_shallows_mix' }, label = 'MIX' },
  { id = 'fx_shallows_volume', label = 'VOLUME' },
}
local KNOB_Y = 57
local W = 128
local HORIZON, BOTTOM = 27, 39
local MOON_X, MOON_Y, MOON_R = 100, 15, 4
local TIDE_FRAMES = 3 -- readings per pixel of travel: 10 px/s, ~13 s across
local STARS = { { 9, 13 }, { 23, 18 }, { 38, 12 }, { 52, 17 }, { 67, 11 }, { 79, 19 }, { 117, 12 }, { 124, 19 } }
local SC = { 'localhost', 57120 }
local RENEW = 30 -- readings between lease renewals (FxShallows.leaseTime is 5 s)

-- circle with a straight line; start the pen on the circle so nothing stray is drawn
local function circle(x, y, r)
  screen.move(x + r, y)
  screen.circle(x, y, r)
end

local function ellipse(cx, cy, rx, ry)
  local n = 14
  for i = 0, n do
    local a = i / n * 2 * math.pi
    local x, y = cx + math.cos(a) * rx, cy + math.sin(a) * ry
    if i == 0 then screen.move(x, y) else screen.line(x, y) end
  end
  screen.stroke()
end

-- unavailable: nil when the effect can run, else the reason, shown instead of the panel
return function(unavailable)
  local sel = 2 -- start on RATE: the slot is a deliberate choice

  -- what the effect is doing, from its readings
  local hist, head, acc, acc_n = {}, 1, 0, 0 -- the tide: a ring of W samples of modL
  local glow, open, last_step, ripples = 0, 0, nil, {}
  local readings, last_reading, frame = 0, -1, 0

  -- the param id of an item, for items whose id depends on the fx framework
  local function pid(item)
    if item.id then return item.id end
    for _, id in ipairs(item.ids) do
      if params.lookup[id] then return id end
    end
    return item.ids[1]
  end

  local function ready()
    return unavailable == nil and params.lookup['fx_shallows_slot'] ~= nil and params.lookup[pid(ITEMS[6])] ~= nil
  end
  local function raw(id) return params:get_raw(id) end
  local function is_insert() return params:get('fx_shallows_slot') == 4 end

  local function message(lines)
    screen.level(15)
    screen.move(64, 12)
    screen.text_center('SHALLOWS')
    screen.level(5)
    for i, l in ipairs(lines) do
      screen.move(64, 26 + i * 10)
      screen.text_center(l)
    end
  end

  local function bypassed()
    return params.lookup['fx_shallows_bypass'] ~= nil and params:get('fx_shallows_bypass') == 1
  end
  local function in_slot() return params:get('fx_shallows_slot') ~= 1 end
  local function live() return util.time() - last_reading < 0.5 end

  local function spawn_ripple(x, strength)
    if #ripples >= 10 then table.remove(ripples, 1) end
    table.insert(ripples, { x = x, y = math.random(HORIZON + 4, BOTTOM - 3), r = 1, life = 0.5 + 0.5 * strength })
  end

  -- one reading from the effect: the script's tick(), paced by SC
  local function reading(mod_l, step, opening)
    frame = frame + 1
    if acc_n >= TIDE_FRAMES then
      head = head % W + 1
      acc, acc_n = 0, 0
    end
    acc, acc_n = acc + mod_l, acc_n + 1
    hist[head] = acc / acc_n
    open = opening
    glow = open > glow and open or glow * 0.9
    if last_step and math.abs(step - last_step) > 1e-4 then
      spawn_ripple(8 + (step + 1) * 0.5 * (W - 16), math.abs(step - last_step) * 0.5)
    end
    last_step = step
    local damp = params:get('fx_shallows_damp')
    local speed = util.clamp(0.35 + 0.25 / (damp + 0.15), 0.4, 2.0)
    for i = #ripples, 1, -1 do
      local rp = ripples[i]
      rp.r = rp.r + speed
      rp.life = rp.life - 0.022
      if rp.life <= 0 then table.remove(ripples, i) end
    end
  end

  local function amp() return 1 + raw('fx_shallows_depth') * 4 end
  local function surface(x, a)
    local v = hist[(head - 1 - (W - 1 - x)) % W + 1] or 0
    return HORIZON + v * a
  end

  local function draw_sky(b)
    for _, st in ipairs(STARS) do
      screen.level(((frame + st[1] * 7) % 90) < 4 and 6 or 2)
      screen.pixel(st[1], st[2])
      screen.fill()
    end
    circle(MOON_X, MOON_Y, MOON_R)
    if b then
      screen.level(4)
      screen.stroke()
    else
      local rest = 1 + raw('fx_shallows_lpg') * 4
      screen.level(math.floor(math.min(15, rest + glow ^ 0.6 * (15 - rest)) + 0.5))
      screen.fill()
    end
  end

  local function draw_water(b, a)
    screen.level(1)
    screen.move(0, surface(0, a))
    for x = 1, W - 1 do screen.line(x, surface(x, a)) end
    screen.line(W, BOTTOM)
    screen.line(0, BOTTOM)
    screen.close()
    screen.fill()
    -- the moon's reflection: dashes from the waterline down, brighter as the gate opens
    local g = b and 0 or glow ^ 0.6
    local rest = b and 3 or 2 + raw('fx_shallows_lpg') * 2
    local y0 = math.floor(surface(MOON_X, a)) + 2
    local span = BOTTOM - 1 - y0
    for y = y0, BOTTOM - 1, 3 do
      local fade = 1 - (y - y0) / math.max(span, 1) * 0.75
      local sway = (surface(MOON_X - (y - y0), a) - HORIZON) * 0.6 + math.sin(frame * 0.11 + y * 0.6) * (0.6 + g)
      local half = math.max(1, (MOON_R + 1) * fade + math.sin(frame * 0.07 + y) * 1.2)
      local lvl = math.floor((rest + g * (15 - rest)) * fade + 0.5)
      if lvl > 1 then
        screen.level(lvl)
        screen.move(MOON_X + sway - half, y)
        screen.line(MOON_X + sway + half, y)
        screen.stroke()
      end
    end
    for _, rp in ipairs(ripples) do
      local lvl = math.floor(rp.life * 10 + 0.5)
      -- the pool is shallow: a ring that outgrows it is gone
      if lvl > 1 and rp.y + rp.r * 0.32 < BOTTOM and rp.y - rp.r * 0.32 > HORIZON - 2 then
        screen.level(lvl)
        ellipse(rp.x, rp.y, rp.r, rp.r * 0.32)
      end
    end
    screen.level(b and 5 or (in_slot() and 13 or 4))
    screen.move(0, surface(0, a))
    for x = 1, W - 1 do screen.line(x, surface(x, a)) end
    screen.stroke()
  end

  -- the pool: alive while readings arrive, still (and saying why) otherwise
  local function draw_pool()
    local b = bypassed()
    local a = (b or not in_slot()) and 0 or amp()
    -- no readings: the gate's light and the ripples go with them
    if not live() then glow, ripples = 0, {} end
    draw_sky(b)
    draw_water(b, a)
    local why = (not in_slot()) and 'pick a slot' or (b and 'do not dive') or (not live() and readings == 0 and '...')
    if why then
      screen.level(6)
      screen.move(48, BOTTOM - 2)
      screen.text_center(why)
    end
  end

  local function draw_knobs()
    for i = 2, #ITEMS do
      local x = 11 + (i - 2) * 21
      local on = sel == i
      local dim = ITEMS[i].label == 'MIX' and not is_insert()
      local a = math.pi * 0.75 + raw(pid(ITEMS[i])) * math.pi * 1.5
      screen.level(on and 12 or (dim and 1 or 3))
      circle(x, KNOB_Y, 4)
      screen.stroke()
      screen.level(on and 15 or (dim and 2 or 5))
      screen.move(x, KNOB_Y)
      screen.line(x + math.cos(a) * 4, KNOB_Y + math.sin(a) * 4)
      screen.stroke()
    end
  end

  local function draw_panel()
    -- header: name, and the slot (bright when it's in use or selected)
    screen.level(4)
    screen.move(1, 7)
    screen.text('SHALLOWS')
    local slot = params:string('fx_shallows_slot')
    screen.level(sel == 1 and 15 or (params:get('fx_shallows_slot') ~= 1 and 8 or 3))
    screen.move(127, 7)
    screen.text_right(slot)
    if sel == 1 then
      screen.move(127 - screen.text_extents(slot), 9)
      screen.line(127, 9)
      screen.stroke()
    end
    draw_pool()
    -- the selected control, large enough to read at a glance
    local item = ITEMS[sel]
    local value = params:string(pid(item))
    if item.label == 'MIX' and not is_insert() then value = 'insert only' end
    screen.level(6)
    screen.move(1, 45)
    screen.text(item.label)
    screen.level(15)
    screen.move(127, 45)
    screen.text_right(value)
    draw_knobs()
  end

  -- watching: osc.event belongs to the script, so chain what's there (as the fx rack's page does),
  -- and look again on every input in case a script started meanwhile. Each time we chain, it's a new
  -- handler with its own link to the one before: if something hooks in on top of ours, the old one
  -- stays in the chain and still passes the script's messages on.
  local handler, previous
  local function watch(on) osc.send(SC, '/fx_shallows/watch', { on and 1 or 0 }) end
  local function on_reading(args)
    if not handler or not ready() then return end -- closed, or no script
    readings, last_reading = readings + 1, util.time()
    if readings % RENEW == 0 then watch(true) end
    reading(tonumber(args[1]) or 0, tonumber(args[3]) or 0, tonumber(args[4]) or 0)
    mods.menu.redraw()
  end
  local function listen()
    if handler and osc.event == handler then return end
    local below = osc.event
    handler = function(path, args, from)
      if path == '/fx_shallows/field' then
        on_reading(args)
      elseif below then
        below(path, args, from)
      end
    end
    previous = below
    osc.event = handler
  end
  local function unlisten()
    if handler and osc.event == handler then osc.event = previous end
    handler, previous = nil, nil
  end

  -- every input renews the lease too: readings stop while the effect has no slot or is bypassed
  local function touch()
    if ready() then
      listen()
      watch(true)
    end
  end

  local menu = {}

  function menu.init()
    readings, last_reading, last_step, ripples = 0, -1, nil, {}
    touch()
  end

  function menu.deinit()
    -- even with the script gone: the unit outlives it in the rack
    if unavailable == nil then watch(false) end
    unlisten()
  end

  function menu.key(n, z)
    if z ~= 1 then return end
    touch()
    if n == 2 then
      mods.menu.exit()
    elseif n == 3 and ready() then
      params:set('fx_shallows_kick', 1)
      if not live() then spawn_ripple(math.random(12, W - 12), 1) end
      mods.menu.redraw()
    end
  end

  function menu.enc(n, d)
    if not ready() then return end
    if n == 2 then
      sel = util.clamp(sel + d, 1, #ITEMS)
    elseif n == 3 then
      params:delta(pid(ITEMS[sel]), d)
    end
    touch()
    mods.menu.redraw()
  end

  function menu.redraw()
    screen.clear()
    screen.aa(0)
    screen.line_width(1)
    if unavailable then
      message(unavailable)
    elseif not ready() then
      message({ 'no script running:', 'load one to use the effect' })
    else
      draw_panel()
    end
    screen.update()
  end

  return menu
end
