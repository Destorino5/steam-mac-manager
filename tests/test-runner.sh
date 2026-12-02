#!/bin/sh
# Isolated invocation of the same run file Steam will execute.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tool="$work/Tool with spaces"
runtime="$work/Test runtime"
base="$work/Library on USB/steamapps/compatdata/42"
mkdir -p "$runtime/scripts" "$base/pfx"
cp -R Resources/adapter/tool "$tool"
printf '%s\n' "$runtime" > "$tool/runtime-path"
printf important > "$base/pfx/local-save"
cat > "$runtime/scripts/steam-run" <<'STUB'
#!/bin/sh
set -eu
[ "$#" -eq 4 ]
[ "$1" = waitforexitandrun ]
[ "$2" = '/A game/Play.exe' ]
[ "$3" = '-novid' ]
[ "$4" = '$(false) "quoted"' ]
[ "$STEAM_COMPAT_APP_ID" = 42 ]
[ -d "$STEAM_COMPAT_DATA_PATH" ]
[ "$MTL_HUD_ENABLED" = 1 ]
[ "$HADRON_VSYNC" = off ]
[ "$HADRON_PRECISE_SCROLLING" = 1 ]
[ "$DXMT_METALFX_SPATIAL_SWAPCHAIN" = 1 ]
[ "$DXMT_CONFIG" = 'dxgi.foo=7;d3d11.metalSpatialUpscaleFactor=2.0' ]
mkdir -p "$STEAM_COMPAT_DATA_PATH/pfx"
printf hadron > "$STEAM_COMPAT_DATA_PATH/pfx/save"
exit 27
STUB
chmod +x "$runtime/scripts/steam-run"
export STEAM_COMPAT_DATA_PATH="$base/"
[ "$("$tool/run" getcompatpath)" = "$base/smm-hadron" ]
[ ! -e "$base/smm-hadron" ]
unset SMM_HADRON_HUD SMM_HADRON_VSYNC SMM_HADRON_SCROLL SMM_HADRON_SCALE
export DXMT_CONFIG='d3d11.metalSpatialUpscaleFactor=1.5;dxgi.foo=7'
code=0
"$tool/run" waitforexitandrun '/A game/Play.exe' '-novid' '$(false) "quoted"' SMM_HADRON_HUD=1 SMM_HADRON_VSYNC=off SMM_HADRON_SCROLL=1 SMM_HADRON_SCALE=2.0 || code=$?
[ "$code" = 27 ]
[ "$(cat "$base/pfx/local-save")" = important ]
[ "$(cat "$base/smm-hadron/pfx/save")" = hadron ]
if "$tool/run" unsupported; then exit 1; fi
if STEAM_COMPAT_DATA_PATH="$work" "$tool/run" run; then exit 1; fi
if STEAM_COMPAT_DATA_PATH="" "$tool/run" run; then exit 1; fi
mkdir -p "$work/compatdata/43"
ln -s "$base" "$work/compatdata/43/smm-hadron"
if STEAM_COMPAT_DATA_PATH="$work/compatdata/43" "$tool/run" run; then exit 1; fi
echo 'PASS runner verbs, arguments, exit status, scoped settings, external library, prefix isolation and path checks'
