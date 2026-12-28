# AGENTS.md: shallows

A norns script with a custom SuperCollider engine: a **k-field modulator**, after the signal flow of
the Fairfield Circuitry _Shallow Water_ BBD pedal. Audio in → randomly modulated short delay
(non-cyclical vibrato/chorus/flanger, tape-ish) → envelope-driven low pass gate → out, with an
animated "moonlit pool" screen.

The name is deliberately not "Shallow Water": it's an homage, not the product. Keep Fairfield's name
only in the README credit.

## Status (2026-12-15)

- v1.0.0 works on the user's **norns shield** (stable firmware). They're still testing it by ear.
- Verified offline: engine compiles, NRT render shows random pitch steps, the Lua harness passes,
  and the screen preview renders cleanly.
- **Not yet measured on hardware:** CPU/xruns on the shield's Pi; whether the defaults and ranges
  feel right with real sources.
- Possible next steps, to do only if asked: tune ranges/curves from the user's listening notes;
  CPU check; MIDI/clock-synced RATE; grid/arc support.

## Files

```
shallows.lua               entry: UI, enc/key, polls, animation clock, cleanup
lib/shallows_engine.lua    params (specs, formatters, actions → engine commands), panel table, monitor helpers
lib/Engine_Shallows.sc     Engine_Shallows : CroneEngine; *kfield (the shared DSP); SynthDef \shallows_kfield; commands + polls
lib/FxShallows.sc          the k-field as an fx mod effect (SynthDef \fxShallows), duck-typed: see "fx mod effect"
lib/mod.lua                the fx mod effect's Lua side: the "fx shallows" param group in every script
lib/mod_menu.lua           SYSTEM > MODS > SHALLOWS page for the effect (live pool + knob panel)
README.md                  user docs (controls, params, install)
test/run_tests.sh          offline test suite (see Testing)
test/*                     harness.lua, mod_harness.lua, fx.scd, frame.lua, raster.py, render.scd, analyze.py, lpg_sweep.scd,
                           lpg_analyze.py, CroneEngineStub.sc.stub
```

Install on the device: copy the folder to `dust/code/shallows/`. **SYSTEM > RESTART** is needed only
when `Engine_Shallows.sc` changes; Lua-only changes need just a script reload.

## Source of truth for the design

The pedal's spec sheet: <https://cdn.shopify.com/s/files/1/0234/8231/files/KFM-specs.pdf>
(extract it with `pdftotext -layout`). The topology and controls map to it as follows:

| Pedal                                                                                      | Here                                                                                                                                    |
| ------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------- |
| Pseudo-random generator: random voltages at random intervals; RATE sets the interval range | `TDuty.kr(Dwhite(0.04, 2.0) / rate)` triggers `Demand.kr(Dwhite(-1, 1))`. Each channel has its own stream.                              |
| Integrator/noise filter; DAMP sets the slope                                               | two cascaded `Lag.kr` (damp/2 each)                                                                                                     |
| DEPTH (focused on subtle)                                                                  | sweep = `depth^1.5 * 20 ms`, added one-sided to the resting delay (`time`, default 8 ms)                                                |
| Anti-aliasing + BBD delay line                                                             | 2×LPF 12 kHz → `DelayC` (max 0.1 s) → LPF that tracks the delay, `(1024 / (2·dt)) · 0.3`, clipped to 1.5–16 kHz                         |
| BBD noise, revealed by LPG                                                                 | `PinkNoise` added after the delay, before the recovery filter (`noise` param)                                                           |
| Envelope follower → VC low pass (recovery filter), LPG amount                              | `Amplitude.kr` → dB window −54..−6 dBFS → 0..1, × `sqrt(lpg)`·1.3, clipped → `open`. Cutoff = `floor·(18000/floor)^open`; RLPF+LPF; plus a mild VCA `open → 0.55..1` |
| LPG adjust trimpot                                                                         | `floor` (param "lpg adjust", default 500 Hz)                                                                                            |
| BOOST/PAD jumpers                                                                          | "input stage" option: −6 / 0 / +6 dB into a `tanh` soft clip                                                                            |
| MIX (full wet = vibrato), VOLUME (unity at noon)                                           | `XFade2` equal-power; volume in dB on the Lua side, linear amp on the engine                                                            |
| (extra)                                                                                    | `stereo` (option order is PSET-stable, append only): 0 mono = L+R, one field; 1 wide = L/R separate, independent fields (default); 2 mono > wide = L+R into both lines, independent fields (for guitar). Routing weights `sep` (mode 1) and `indep` (mode > 0) are lagged to avoid clicks. |
| (extra)                                                                                    | `bypass` (20 ms crossfade to the dry input, routed like the field: the mono modes send the sum to both sides), `kick` (forces a step now and rerolls the interval) |
| (extra)                                                                                    | fx mod sends: `send_a`/`send_b` (0..1) copy the final output (post-volume, bypass included) to the global `~sendA`/`~sendB` stereo buses, read once in `alloc`. If they're nil, the sends go to an owned private `sinkBus`, never to the main out (doubledecker's `? outputBus` fallback would double the dry signal). Inserts need nothing from us. |

Engine polls (Lua polls them at 30 Hz): `shallows_mod_l`, `shallows_mod_r` (the integrated modulation, −1..1),
`shallows_step` (the latest random target), `shallows_open` (filter openness, 0..1).

## fx mod effect

The same folder is also a mod (SYSTEM > MODS > shallows) that adds the k-field to the fx mod as an
effect for any script: insert, send a or send b. It works only with the fx mod installed in
`dust/code/fx` and enabled; otherwise `lib/mod.lua` prints a line and returns early.

- **Three fx frameworks.** sixolet/fx and the sonocircuit fork take the v1 plugin interface
  below. **vehka/fx (`v2` branch, "the rack") is what the user's norns runs**: there shallows is a
  native unit (see "vehka/fx rack" below), never a v1 plugin.
- **DSP is shared:** `Engine_Shallows.kfield(rawL, rawR, mix, bypass, ctl)` builds the whole field with
  NamedControls and returns `(out:, modL:, modR:, step:, open:)`. The engine SynthDef passes lagged
  `mix`/`bypass` controls; `\fxShallows` passes `1, 0` (full wet, no bypass). Change the sound there,
  once.
- **No FxBase subclass.** norns compiles every `.sc` under `dust/code`, enabled or not, so naming
  `FxBase`/`FxSetup` would break SuperCollider for every script user without the fx mod.
  `FxShallows` is a plain class: `*initClass` looks up `\FxSetup.asClass`, runs its initClass first
  (it resets the plugin list), and registers. It implements the plugin interface itself
  (`addSynthdefs`, `listenOSC`, `handleSlot`), mirroring FxBase for both variants, picked by
  `FxSetup.respondsTo(\sendGroup)`: the sonocircuit fork (one `sendGroup`, `\FxReplacer` with
  inBus/outBus after the effect) or sixolet's original (`~sendAGroup`/`~sendBGroup`, `\replacer`
  with in/out, effect at the head). If the fx framework changes, recheck `handleSlot`.
- OSC: `/fx_shallows/slot`, `/fx_shallows/set`. Engine-unit values (volume linear, time in s,
  input in dB, stereo 0..2); `t_kick` is never stored, or every new slot would start with a kick.
- Lua: `script_post_init` hook named `fx shallows post init`, which sorts after the fork's
  `_fx mod post init` (groups + "fx" separator). It adds the group, then bangs its own params
  (values first, slot last), since they arrive after the script's own bang. The slot bang (`none`)
  also clears a slot left from the previous script. Host PSETs save the values, but a script's
  startup PSET load runs before the group exists, so it starts at defaults.
- Param IDs (stable): `fx_shallows` (group, 13), `fx_shallows_slot`, `fx_shallows_slot_drywet`,
  `fx_shallows_rate`, `_damp`, `_depth`, `_lpg`, `_volume`, `_time`, `_floor`, `_input`, `_noise`,
  `_stereo`, `_kick`. Specs and formatters come from `Shallows.specs`/`Shallows.fmt`.
- **vehka/fx rack.** Detected by `\FxUnit.asClass` (SC) and `fx.register` (Lua). SC:
  `FxUnit.register(\shallows, { |in| FxShallows.rackField(in) }, (title:, tail: 0.1))` from
  `*initClass`, returning before the v1 registration (the rack's `FxSetup` is a v1 shim whose
  legacy wrapper sets `plugin.syn`/`plugin.drywet`, which our duck class can't take: that was the
  first on-device bug, `drywet_ not understood`, and the effect never sounded). Lua:
  `fx.register{name = 'shallows', params = {...}}`; the rack makes the group, slot, dry/wet
  (`fx_shallows_mix`), bypass (`fx_shallows_bypass`), adds them after the script's init, restores
  and places the unit; no hook of ours. The rack sends param values raw (`/fx/set shallows key
  value`), so params whose units differ use keys of their own under the v1 param IDs
  (`param_id`): `volume_db`, `time_ms`, `input_i`, `stereo_i`; `rackField` converts them via
  `kfield`'s `ctl`. `t_kick` is a binary trigger.
- **SYSTEM > MODS page** (`lib/mod_menu.lua`, registered even when fx is missing so it can say
  why; "no script running" when the params don't exist). E1 belongs to the system menu, so it's
  E2 select (SLOT, RATE, DAMP, DEPTH, LPG, MIX = the slot's dry/wet, VOLUME), E3 change, K2 back
  (`mods.menu.exit`), K3 kick. It edits the real params. MIX reads "insert only" outside insert.
  The pool is the script's screen in small (tide = modL, a ripple per new step, moon = gate,
  reflection), fed by **watching**, below. It says "pick a slot" / "do not dive" (the rack's
  bypass) / "..." (no readings yet: SC not restarted after an update?) when still.
- **Watching** (all three frameworks). The page's `init` sends `/fx_shallows/watch 1` to sclang
  (and again every 30 readings and on every input), `deinit` sends 0. `FxShallows.watch` sets the
  `\watch` control on the unit the params drive (the rack's `\shallows`, not its copies; or the v1
  plugin, stored so a new slot starts watched). `FxShallows.watched` wraps the field:
  `SendReply.kr(Impulse.kr(30) * (\watch > 0), '/fxShallows', [modL, modR, step, open])`; an
  `OSCdef` (permanent, made at `StartUp`) forwards it to matron (port 10111) as
  `/fx_shallows/field`. A lease of `leaseTime` = 5 s: a reading after it lapsed switches watching
  off instead, so a matron restart with the page open can't leave OSC flowing into other scripts.
  Lua chains `osc.event` like the rack's own page (keeps the script's handler, restores it on
  `deinit`). No metro/clock: a script's cleanup frees them all; the readings pace the redraws.
  A bypassed rack unit is paused, so it sends nothing.
- Effect and page tried on hardware (rack); watching not yet.

## Params (stable IDs: keep them for PSET/PMAP compatibility)

Panel: `shallows_rate`, `shallows_damp`, `shallows_depth`, `shallows_lpg`, `shallows_mix`, `shallows_volume`.
INSIDE: `shallows_time` (ms), `shallows_floor`, `shallows_input`, `shallows_noise`, `shallows_stereo`,
`shallows_monitor`, `shallows_bypass`, `shallows_kick` (trigger).
FX SENDS (created only if `require('core/mods').is_loaded('fx')`): `shallows_send_a`, `shallows_send_b`.
Separators: `shallows_panel`, `shallows_inside`, `shallows_fx`.
Startup policy: session autosave. `cleanup()` writes `norns.state.data .. 'session.pset'` (absolute path,
so it's not a numbered PSET and doesn't change `pset_last`), only after a complete init. `init()` reads it
silently if present, forces `shallows_bypass` to 0 silently, then does one `params:bang()`. Numbered
PSETs are never auto-loaded. Renaming a param ID orphans its saved session value (it's skipped).
`lib/session.lua` saves and restores only the script's own params (those `add_params` adds), never the system's in the
same paramset, which `params:write` would include (reverb, compressor, softcut inputs). The same file is in harold,
householder, longevity, shallows, wilco, pollen and terrarium.

## UI

- E1 pages through the pairs (RATE·DAMP / DEPTH·LPG / MIX·VOLUME); E2/E3 edit the lit pair.
- K2 kicks a step and adds a ripple; K3 toggles bypass ("do not dive"), as in the sibling scripts. (On the
  mods page K3 kicks, because K2 is back there.)
- Screen: the waterline is a slow tide of `mod_l`, newest at the right edge, drifting right to left
  (ring of `W` samples). The newest sample is a running average refreshed every frame and committed
  every `TIDE_FRAMES` = 5 frames (6 px/s, ~21 s across). Height ∝ depth. One line only.
  Ripples land across the pool, x by step value. The moon is a plain disc whose level follows
  `glow` (`open` with instant rise, ×0.9 per frame fall) on top of a resting level set by the LPG
  knob: `rest = 1 + lpg·4`, level = `rest + glow^0.6·(15 − rest)` (power 0.6, since the OLED compresses
  high levels). Outline when bypassed. The reflection's resting level is `2 + lpg·2` (never gone). The reflection is always drawn: dashes from
  the waterline under the moon down to the floor, swaying with the surface, brighter with `glow`.
  User-rejected designs, don't bring them back: a dim offset ghost line for `mod_r`; a center-out
  waterline with ripples at the center; rings/halos around the moon; a reflection that disappears
  when the gate closes; a 1 px/frame scroll (too fast).
  Six mini knobs at the bottom; the text brightens for 1.5 s after a turn.
- Rendering: a `clock.run` loop at 30 fps calls `tick()` and then the global `redraw()`, so menu
  suppression works.

## Lessons learned (don't regress these)

1. **System input monitor.** norns' MIX "monitor" sends the dry input straight to the outputs, beside
   the engine. Core doesn't reset it between scripts. That's why the user heard mostly dry at 100% wet.
   The script calls `audio.level_monitor(0)` from the `shallows_monitor` action, never
   `params:set('monitor_level')`, which would persist into system state. `cleanup()` restores it from
   `params:get('monitor_level')`, falling back to `norns.state.mix.monitor`. Bang order is safe: system
   params come before script params.
2. **Stray lines from circles.** `screen.text` (cairo_show_text) leaves the pen at the end of the text,
   and `screen.circle` (cairo_arc) joins the pen to the arc. That drew a diagonal line on the device.
   Always use the local `circle()` helper, which moves to `(x + r, y)` first.
3. **Mono sources in one jack.** In _wide_ a guitar in the left input only comes out left only,
   which is why _mono > wide_ exists. Bypass must follow the field routing too, or it collapses to
   one side in the mono modes.
4. **LPG range.** The old `envN(−60..0 dB)·lpg·2` mapping sat in the muffled zone for the first
   quarter and pinned the filter open above ~70% (the user felt both halves were dead). It's now
   `envW(−54..−6 dB)·sqrt(lpg)·1.3`. `test/lpg_sweep.scd` checks that the centroid rises at every
   step: 303/678/992/1461/1926/2332 Hz at lpg 0/.1/.25/.5/.75/1 with a −18 dBFS saw.
5. **Depth was too subtle** at the old curve (`depth²·12 ms`, default 0.35, about 8 cents). It's now
   `depth^1.5·20 ms`, default 0.5, giving about ±40–50 cents peaks with the default damp.
6. **Never ship a `.sc` stub** in this folder: norns compiles every `.sc` under `dust/code`, so a
   duplicate `CroneEngine` would break SuperCollider. The test stub is stored as `.sc.stub`.
7. `engine.*` commands run only after the engine loads. Don't send engine commands from Lua `cleanup()`.
8. **fx mod buses.** sixolet/fx makes `~sendA`/`~sendB` at SC startup; the sonocircuit fork makes them on
   `/fxmod/alloc` at `script_pre_init`, which matron sends before the engine load. `mods.is_loaded`
   is true only after an enable plus a restart. Guide: https://splines.cc/guides/fx/
9. **Never name an optional class in a `.sc` here.** `lib/FxShallows.sc` compiles on every norns
   that has shallows, fx mod or not: look classes up with `\Name.asClass` (see "fx mod effect").
10. **CPU pass, tried and reverted (2026-12-17).** With an empty fx rack scsynth already reports
   ~15.5% on the Pi 3B; shallows in an insert adds ~4–5 points. A pass that saved 34% in an NRT
   benchmark (one shared OnePole-filtered white hiss instead of two `PinkNoise`, `DelayL` for
   `DelayC`, no `Lag.ar` on the delay time, a control-rate tracking LPF, one 12 kHz pre-LPF) made
   no visible difference on the device and sounded worse to the user. Keep these parts as they
   are; the sound is worth the CPU.

## Testing

```bash
test/run_tests.sh [path/to/norns-checkout] ["tag ..."]   # defaults: ../norns (then ../../norns), "v2.9.4 origin/main"
```

The Lua stages (core export, script harness, fx v1 and rack harnesses) run once per core: stable v2.9.4 and master (`origin/main`, 3.x) by default, each with a fresh data folder; the previews and SuperCollider stages use the first. A ref missing from the checkout is skipped (`git fetch` in ../norns). The owner's norns follows master (2026-12-21).

It does the following:

1. `luac -p`.
2. Runs `harness.lua` against the real norns `paramset`/`controlspec` from the tag. It checks that
   every engine command is banged, kick doesn't fire on bang, full encoder sweeps work, keys work,
   the fx sends exist and reach the engine (with a mocked fx mod), the session file round-trips
   (values restored, bypass forced off), 600 animation frames run, screen levels are valid integers with no NaNs, and the monitor is muted
   and then restored.
3. `frame.lua` + `raster.py` render `play.png`/`bypass.png` previews. They emulate cairo's
   text-pen/arc behavior; the font is approximate.
4. Compiles the engine with a stub `CroneEngine` and NRT-renders a 440 Hz pulsed tone through the
   SynthDef three times: wide with both inputs, then mono and mono > wide with the left input only
   (a guitar in one jack). Expect equal RMS on both sides in all three; LRcorr 1.0 for mono, below 1
   for the wide modes, and 1.0 after the bypass at 8 s. A fourth run routes send A to the main out
   at level 1: RMS must double (0.131 → 0.262). `analyze.py` prints the per-100 ms frequency, RMS, NaN check and L/R correlation.
   Bypass should read a steady 440 Hz with LRcorr 1.0.
5. fx mod effect, if an fx checkout exists (`FX_CHECKOUT`, default `../fx`, with remote `upstream`
   = sixolet/fx): `mod_harness.lua` runs `lib/mod.lua` against the real `fx/lib/fx.lua` (quiet
   when fx is disabled, 13 params, defaults sent before the slot, unit conversions, two script
   loads) and drives the mods menu page (messages, E2/E3 sweeps, K2/K3; watching: 240 fake
   readings redraw it, the lease is renewed, the script's `osc.event` still gets its messages and
   is restored on deinit), rendering `menu_*.png` previews (`menu_live`, `menu_noslot`, ...). `fx.scd` compiles `FxShallows` beside the fork and the original framework and checks
   registration, the nodes and groups for insert/send a/send b, `/set` and `/slot`, watching
   (the def has the SendReply, a reading is forwarded, a stale lease stops it), then
   NRT-renders `\fxShallows` (440 Hz, no NaN). The normal engine compile (no fx on the path)
   proves SuperCollider still compiles without the fx mod.
6. vehka/fx rack, only with `FX_RACK=<checkout of vehka/fx v2>`: `mod_rack_harness.lua` runs the
   rack's own `core.add_params` on our declaration (all `fx_shallows_*` IDs, `/fx/set` keys, the
   menu page placing the unit and editing `fx_shallows_mix`, watching, bypass); `fx_rack.scd`
   checks the native unit (no legacy twin), watching on the unit, builds `fxu_shallows` and renders it in place on bus 0 (volume_db −6 at 2 s
   halves the RMS, 0.120 → 0.061). The device's copy can be fetched with
   `scp -r we@<norns>:dust/code/fx/lib <dir>/` (it has local edits on top of `v2`).
   SendReply can't fire in NRT; a real-time check (done once, not in the suite): `jackd -r -d
   dummy -r 48000 -p 64`, boot a server, `/d_load` a def wrapping `FxShallows.watched`, set
   `\watch` 1: ~30 readings/s, `open` follows the pulses, nothing after the lease lapses.

Environment notes:

- The local `lua` is 5.5, while norns is 5.3: the harness shims `math.pow`.
- Python deps run through `uv run --with numpy/soundfile/pillow`; no global install.
- The project lives at `~/projects/Music/shallows` (a git repo; commit only when asked). The local
  norns checkout at `../norns` is on a 3.x branch. Read stable code with
  `git show v2.9.4:<path>`.
- Target **stable 260102 / v2.9.4** and master (3.x), which the owner's norns follows; there's no beta-only API use.
- The noseda skill (`.claude/skills/noseda` in this repo) holds the norns conventions used here.
