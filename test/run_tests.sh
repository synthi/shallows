#!/usr/bin/env bash
# Offline checks for shallows (no norns needed).
# usage: test/run_tests.sh [path/to/norns-checkout] ["tag ..."]   (default checkout: ../norns, then ../../norns)
# env: FX_CHECKOUT (sixolet/fx-style checkout, default ../fx), FX_RACK (vehka/fx v2 checkout, optional)
# needs: lua + luac (5.3+), git; optional: sclang/scsynth, uv (for numpy/soundfile/pillow)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PROJ="$(dirname "$HERE")"
if [ -n "${1:-}" ]; then NORNS="$1"
elif [ -d "$PROJ/../norns" ]; then NORNS="$PROJ/../norns"
else NORNS="$PROJ/../../norns"; fi
# the Lua stages run on every core in TAGS: stable and master (3.x) by default
TAGS="${2:-v2.9.4 origin/main}"
FIRST="${TAGS%% *}"
OUT="$(mktemp -d -t shallows-test-XXXX)"
echo "== output: $OUT"

echo "== lua syntax"
luac -p "$PROJ/shallows.lua" "$PROJ/lib/shallows_engine.lua" "$PROJ/lib/mod.lua" "$PROJ/lib/mod_menu.lua"

# the core's Lua, then the harnesses that run against it (script, fx v1, fx rack)
lua_stages() {
  echo "== norns core $TAG"
  rm -rf "$OUT/core" "$OUT/data"; mkdir -p "$OUT/core"
  git -C "$NORNS" archive "$TAG" lua | tar -x -C "$OUT/core"

  echo "== lua harness (params, actions, enc/key, animation clock, monitor mute/restore)"
  status=0
  lua "$HERE/harness.lua" "$OUT/core" "$PROJ" "$OUT/data/" > "$OUT/harness.log" 2>&1 || status=$?
  grep -v "clobber\|maintainer\|collision\|^!!!" "$OUT/harness.log" || true
  [ "$status" = 0 ] || { echo "lua harness failed ($TAG)"; exit 1; }

  FX="${FX_CHECKOUT:-$PROJ/../fx}"
  if [ -f "$FX/lib/fx.lua" ]; then
    echo "== fx mod effect: lib/mod.lua against $FX/lib/fx.lua"
    lua "$HERE/mod_harness.lua" "$OUT/core" "$PROJ" "$FX" "$OUT"
    if command -v uv >/dev/null; then
      uv run -q --no-project --with pillow python -I "$HERE/raster.py" "$OUT" menu_nofx menu_noscript menu_slot menu_depth menu_mix menu_live menu_noslot
      echo "   $OUT/{menu_nofx,menu_noscript,menu_slot,menu_depth,menu_mix,menu_live,menu_noslot}.png"
    fi
  else
    echo "== fx mod effect: no fx checkout at $FX (set FX_CHECKOUT), skipped"
  fi

  # vehka/fx (the rack, v2 branch): set FX_RACK to a checkout of it
  FX_RACK="${FX_RACK:-}"
  if [ -n "$FX_RACK" ] && [ -f "$FX_RACK/lib/core.lua" ]; then
    echo "== fx rack (vehka/fx): lib/mod.lua against $FX_RACK/lib/core.lua"
    lua "$HERE/mod_rack_harness.lua" "$OUT/core" "$PROJ" "$FX_RACK"
  fi
}
for TAG in $TAGS; do
  if ! git -C "$NORNS" rev-parse -q --verify "$TAG^{commit}" >/dev/null; then
    echo "== norns core $TAG: not in $NORNS (git fetch there?), skipped"
    continue
  fi
  lua_stages
done
# the later stages (previews, SuperCollider) use the first core
TAG="$FIRST"
rm -rf "$OUT/core"; mkdir -p "$OUT/core"
git -C "$NORNS" archive "$TAG" lua | tar -x -C "$OUT/core"

if command -v uv >/dev/null; then
  echo "== screen preview"
  lua "$HERE/frame.lua" "$OUT/core" "$PROJ" "$OUT"
  uv run -q --no-project --with pillow python -I "$HERE/raster.py" "$OUT" play mono bypass gate_closed gate_half gate_open lpg_0 lpg_50 lpg_100
  echo "   $OUT/{play,mono,bypass,gate_closed,gate_half,gate_open,lpg_0,lpg_50,lpg_100}.png"
fi

if command -v sclang >/dev/null; then
  echo "== engine compile + NRT render"
  mkdir -p "$OUT/stub"
  cp "$HERE/CroneEngineStub.sc.stub" "$OUT/stub/CroneEngineStub.sc"
  cat > "$OUT/lang.yaml" <<YAML
includePaths:
  - $OUT/stub
  - $PROJ/lib
excludePaths: []
postInlineWarnings: false
YAML
  # mode/feed/name: wide with both inputs; mono and mono>wide with the left input only (guitar)
  # last run: send A routed to the main out at level 1 -> RMS should double (0.131 -> 0.262)
  for run in "1 both out.wav 0" "0 left mono_left.wav 0" "2 left monowide_left.wav 0" "1 both send_a.wav 1"; do
    set -- $run
    echo "-- field=$1 feed=$2 send_a=$4 -> $3"
    (cd "$OUT" && timeout 120 sclang -l "$OUT/lang.yaml" "$HERE/render.scd" "$OUT" "$1" "$2" "$3" "$4" > "$OUT/render-$3.log" 2>&1) || true
    grep -i "error\|RENDER DONE" "$OUT/render-$3.log" || { echo "render failed, see $OUT/render-$3.log"; exit 1; }
    if command -v uv >/dev/null; then
      uv run -q --no-project --with numpy --with soundfile python -I "$HERE/analyze.py" "$OUT/$3"
    fi
  done
  # fx mod effect: compiled beside each fx framework variant (needs a checkout of the fx mod with
  # remote "upstream" = sixolet/fx; the default branch is the sonocircuit-style fork)
  if [ -d "$FX/lib" ]; then
    mkdir -p "$OUT/fx_fork" "$OUT/fx_original"
    cp "$FX"/lib/*.sc "$OUT/fx_fork/"
    git -C "$FX" archive upstream/main lib 2>/dev/null | tar -x -C "$OUT/fx_original" --strip-components=1 || true
    for v in fork original; do
      ls "$OUT/fx_$v"/*.sc >/dev/null 2>&1 || { echo "-- fx $v: no sources, skipped"; continue; }
      echo "-- fx mod effect, $v framework"
      sed "s|excludePaths|  - $OUT/fx_$v\nexcludePaths|" "$OUT/lang.yaml" > "$OUT/lang_fx_$v.yaml"
      mkdir -p "$OUT/fx_$v/out"
      (cd "$OUT" && timeout 120 sclang -l "$OUT/lang_fx_$v.yaml" "$HERE/fx.scd" "$OUT/fx_$v/out" "$v" > "$OUT/render-fx-$v.log" 2>&1) || true
      grep "^OK\|^FAIL\|CHECKS" "$OUT/render-fx-$v.log" || { echo "fx render failed, see $OUT/render-fx-$v.log"; exit 1; }
      grep -q "CHECKS PASSED" "$OUT/render-fx-$v.log" || exit 1
      if command -v uv >/dev/null; then
        uv run -q --no-project --with numpy --with soundfile python -I -W ignore "$HERE/analyze.py" "$OUT/fx_$v/out/fx.wav" | grep -v "^ch \|nan.*nan"
      fi
    done
  fi
  if [ -n "$FX_RACK" ] && [ -f "$FX_RACK/lib/FxUnit.sc" ]; then
    echo "-- fx rack effect (vehka/fx): native unit, def, NRT render"
    mkdir -p "$OUT/fx_rack/out"
    cp "$FX_RACK"/lib/*.sc "$OUT/fx_rack/"
    sed "s|excludePaths|  - $OUT/fx_rack\nexcludePaths|" "$OUT/lang.yaml" > "$OUT/lang_fx_rack.yaml"
    (cd "$OUT" && timeout 120 sclang -l "$OUT/lang_fx_rack.yaml" "$HERE/fx_rack.scd" "$OUT/fx_rack/out" > "$OUT/render-fx-rack.log" 2>&1) || true
    grep "^OK\|^FAIL\|CHECKS" "$OUT/render-fx-rack.log" || { echo "fx rack render failed, see $OUT/render-fx-rack.log"; exit 1; }
    grep -q "CHECKS PASSED" "$OUT/render-fx-rack.log" || exit 1
    if command -v uv >/dev/null; then
      uv run -q --no-project --with numpy --with soundfile python -I -W ignore "$HERE/analyze.py" "$OUT/fx_rack/out/fx_rack.wav" | grep -v "^ch \|nan.*nan"
    fi
  fi
  echo "-- lpg sweep (110 Hz saw at -18 dBFS, wet, no modulation): centroid should rise at every step"
  (cd "$OUT" && timeout 120 sclang -l "$OUT/lang.yaml" "$HERE/lpg_sweep.scd" "$OUT" > "$OUT/render-lpg.log" 2>&1) || true
  grep -q "RENDER DONE" "$OUT/render-lpg.log" || { echo "lpg render failed, see $OUT/render-lpg.log"; exit 1; }
  if command -v uv >/dev/null; then
    uv run -q --no-project --with numpy --with soundfile python -I "$HERE/lpg_analyze.py" "$OUT/lpg.wav"
  fi
fi
echo "== done"
