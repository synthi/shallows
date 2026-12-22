# shallows

A k-field modulator for norns. It runs audio from input to output through a short delay whose time is pushed around by **random steps at random intervals**. The result is a non-cyclical vibrato, chorus or flanger with an old-tape wobble. After the delay comes an **envelope-driven low pass gate** that follows your playing.

![shallows display](shallows.png)

It is an homage to the signal flow of the Fairfield Circuitry _Shallow Water_ (a BBD pedal), rebuilt in SuperCollider. It is not a circuit model and has no affiliation with Fairfield.

```txt
in ─ input stage ─ anti-alias ─ modulated delay ─ +hiss ─ recovery LPF/gate ─ mix ─ volume ─ out
              └─ envelope follower ──────────────────────────────┘
random steps (RATE) ─ integrator (DAMP) ─ DEPTH ─┘ delay time
```

## Install

On maiden, run:

```sh
;install https://github.com/glassgarden/shallows
```

or manually install by copying the repository to your `dust/code` folder.

1. Run **SYSTEM > RESTART** once, so SuperCollider compiles `lib/Engine_Shallows.sc`.
2. Select `shallows` from the script list.

shallows mutes the system **monitor** level while it runs, because the engine supplies the dry signal itself (for MIX and bypass). Your previous monitor level comes back when you leave the script.

## Controls

|         |                                                |
| ------- | ---------------------------------------------- |
| E1      | page: RATE·DAMP / DEPTH·LPG / MIX·VOLUME       |
| E2 / E3 | the two lit knobs                              |
| K2      | bypass (the water goes still)                  |
| K3      | disturb the water: a new random step right now |

## The screen

- **Waterline:** the pitch modulation as a slow tide, drifting from right ("now") to left over about 20 seconds. Sharp steps mean low DAMP; slow swells mean high DAMP. The wave height scales with DEPTH.
- **Ripples:** each random step lands in the pool, left or right by its value.
- **Moon:** brightens as the low pass gate opens with your playing, and dims between notes.
- **Reflection:** the moon's light on the water, swaying with the waves and brighter as the gate opens.
- **Knob strip:** all six panel controls; the lit pair is on the current page.

## Params

**SHALLOWS**: these mirror the panel.

- **rate:** how often random steps land. The interval is uniformly random between about 0.04/rate and 2/rate seconds.
- **damp:** the integrator time. Low values give sudden pitch jumps; high values give slow drift. At high damp, add some dry signal to hear it as chorus.
- **depth:** how far the delay time moves, up to a 20 ms sweep. The curve is gentler at the low end; the default of 50% wobbles by roughly ±40 cents.
- **lpg:** how much your envelope opens the recovery filter. Low values are darker and choke quiet notes. High values are brighter, sustain longer, and let the hiss through.
- **mix:** dry ↔ wet, as an equal-power crossfade. Fully wet is vibrato; anything in between is chorus.
- **volume:** output level; 0 dB is unity.

**INSIDE**: the trims you'd find inside the box.

- **delay time:** the resting delay, 8 ms by default. Below about 2 ms it goes flanger-ish; up to 30 ms it gets slap-chorus.
- **lpg adjust:** the recovery filter's resting frequency. Lower it to emphasise the gate.
- **input stage:** pad -6 dB, normal, or boost +6 dB, each into a soft clip.
- **bbd noise:** hiss inside the delay line, which a high LPG reveals.
- **field:** how the two inputs and outputs are used.
  - _mono_: sums L+R into one field, with the same result on both outputs (like the pedal).
  - _wide_ (default): keeps L and R separate, each with its own independent random field. Best for stereo sources.
  - _mono > wide_: sums L+R and feeds it to both sides, each with its own random field. One guitar (in either jack) comes out as a wide stereo chorus.

  In both mono modes, bypass sends the dry sum to both outputs. In _wide_ it passes L and R straight through.

- **dry monitor:** _muted_ (default) or _system level_. The norns input monitor sends dry input straight to the outputs, beside the engine, so with it up even 100% wet still sounds dry. shallows mutes it while running and restores your MIX setting on exit.
- **bypass** and **disturb the water**.

**FX SENDS**: these appear only when the [fx mod](https://splines.cc/guides/fx/) is installed and enabled.

- **send a** / **send b:** how much of shallows' output goes to the effects in the fx mod's _send a_ and _send b_ slots. For example, put a reverb in _send a_ and turn **send a** up. The sends take the final output, after VOLUME, so bypass keeps feeding them the dry signal and tails ring out naturally.

Effects in the fx mod's _insert_ slots work with no setup: they process shallows' whole output.

Your settings are saved when you leave the script (or put norns to sleep) and restored the next time you load it, so you pick up where you left off. Bypass always starts off. Only the script's own settings are kept: norns' reverb, compressor and mix stay as you left them. This session file is separate from your presets: save and load PSETs from PARAMS as usual. Every param can be MIDI-mapped with PMAP.

## As an effect in other scripts

shallows is also an effect for the [fx mod](https://splines.cc/guides/fx/), so you can put the k-field on any script that uses a SuperCollider engine (or nb voices).

1. Install the fx mod in `dust/code/fx`: sixolet's original, the sonocircuit fork, or vehka's rack (`v2` branch). On the rack, shallows is a native unit: place it from the rack page or its **slot**, as with any other effect.
2. In **SYSTEM > MODS**, enable **fx** and **shallows**, then **SYSTEM > RESTART**.
3. Load any script. In PARAMS, open the **fx shallows** group and set **slot**:
   - **insert**: processes the script's whole output. **dry/wet** appears, and works like MIX (full wet is vibrato, halfway is chorus).
   - **send a** / **send b**: processes only what the script sends to that bus. The return is added to the dry sound, so it's a chorus.

For quick access, open **SYSTEM > MODS > SHALLOWS** (K3 on the mod's name) while a script runs. **E2** picks a control (SLOT, RATE, DAMP, DEPTH, LPG, MIX, VOLUME), **E3** changes it, **K3** disturbs the water, **K2** goes back. It edits the same params as the PARAMS group, so PSETs and MIDI mapping still work. While the effect runs, the page shows its pool live, as on the script's screen: the waterline is the modulation, each random step lands as a ripple, and the moon brightens as the gate opens.

The group has RATE, DAMP, DEPTH, LPG, VOLUME and the INSIDE controls (delay time, lpg adjust, input stage, bbd noise, field, disturb the water). There's no MIX or bypass: the slot's dry/wet and _none_ do those jobs. The LPG follows the level of what comes into the effect.

The effect's settings are saved in the host script's PSETs, but they aren't restored when a script starts: each script load starts with the defaults and the slot at _none_.

Without the fx mod, nothing changes: the shallows script works as before and the mod stays off.

## Install

Copy this folder to `dust/code/shallows/`, then run **SYSTEM > RESTART** so SuperCollider compiles `Engine_Shallows`. Select _shallows_ and feed something into the inputs.
