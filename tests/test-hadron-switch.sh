#!/bin/sh
# Exercise the released steam-run path on an existing CrossOver game. Wine and the game are fixtures.
set -eu
upstream=${1:?pass the Hadron 0.4.1 checkout}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
runtime="$work/Released Hadron"
tool="$work/Steam Mac Manager"
base="$work/USB Library/steamapps/compatdata/3590560"
export STEAM_COMPAT_DATA_PATH="$base" STEAM_COMPAT_APP_ID=3590560
export STEAM_COMPAT_CLIENT_INSTALL_PATH="$work/Steam client"
export STEAM_COMPAT_INSTALL_PATH="$work/USB Library/steamapps/common/NUTMEG"
export HADRON_SUPPORT="$work/Hadron support" OPENSSL_armcap=0
mkdir -p "$runtime/scripts" "$runtime/dist/bin" "$runtime/dist/share/wine" "$STEAM_COMPAT_INSTALL_PATH" "$HADRON_SUPPORT" "$STEAM_COMPAT_CLIENT_INSTALL_PATH/legacycompat"
cp "$upstream/scripts/steam-run" "$upstream/scripts/paths.sh" "$upstream/scripts/runtime-versions.sh" "$upstream/scripts/openssl-armcap.sh" "$runtime/scripts/"
cp -R Resources/adapter/tool "$tool"
printf '%s\n' "$runtime" > "$tool/runtime-path"
dll='drive_c/windows/system32/libarm64ecfex.dll'
save='drive_c/users/steamuser/Saved Games/season'
mkdir -p "$base/pfx/drive_c/windows/system32" "$(dirname "$base/pfx/$save")" "$(dirname "$base/smm-hadron/pfx/$save")"
printf 'CrossOver module' > "$base/pfx/$dll"
printf 'FEX registry' > "$base/pfx/system.reg"
printf 'working save' > "$base/pfx/$save"
printf 'Cloud fixture' > "$base/smm-hadron/pfx/$save"
printf '27.0.0.41303-fex\n' > "$base/notproton-build"
printf healthy > "$base/notproton-healthy"
printf 'test log' > "$base/notproton-run.log"
cp -R "$base/pfx" "$work/expected"
export FIXTURE_PREFIX="$base/smm-hadron/pfx"
cat > "$runtime/dist/bin/wine" <<'WINE'
#!/bin/sh
set -eu
[ "$WINEPREFIX" = "$FIXTURE_PREFIX" ]
case "$1" in
    wineboot)
        mkdir -p "$WINEPREFIX/drive_c/windows/system32" "$WINEPREFIX/drive_c/users/steamuser"
        printf 'Hadron registry' > "$WINEPREFIX/system.reg"
        printf 'Hadron module' > "$WINEPREFIX/drive_c/windows/system32/libarm64ecfex.dll"
        printf 'disable\n' > "$WINEPREFIX/.update-timestamp" ;;
    */iscriptevaluator.exe) touch "$WINEPREFIX/helper-ran" ;;
    *) exit 9 ;;
esac
WINE
cat > "$runtime/scripts/play" <<'PLAY'
#!/bin/sh
set -eu
[ "$WINEPREFIX" = "$FIXTURE_PREFIX" ]
[ "$1" = 3590560 ] && [ "$2" = "$STEAM_COMPAT_INSTALL_PATH/RushGame.exe" ]
touch "$WINEPREFIX/game-ran"
PLAY
for stub in "$runtime/dist/bin/wineserver" "$runtime/scripts/mtld3d-prefix" "$runtime/scripts/shortcut-icon"; do
    printf '#!/bin/sh\nexit 0\n' > "$stub"
done
chmod +x "$runtime/dist/bin/"* "$runtime/scripts/"*
if [ "$(uname -s)" != Darwin ]; then
    # Hosted macOS exercises the native lock. This fallback runs the filesystem scenario on Linux.
    mkdir "$work/test-bin"
    printf '#!/bin/sh\nexit 0\n' > "$work/test-bin/lockf"
    chmod +x "$work/test-bin/lockf"
    PATH="$work/test-bin:$PATH"; export PATH
fi
[ "$("$tool/run" getcompatpath)" = "$base/smm-hadron" ]
"$tool/run" run "$STEAM_COMPAT_CLIENT_INSTALL_PATH/legacycompat/iscriptevaluator.exe" 'legacycompat\evaluatorscript_3590560.vdf'
"$tool/run" waitforexitandrun "$STEAM_COMPAT_INSTALL_PATH/RushGame.exe"
test -f "$FIXTURE_PREFIX/helper-ran" && test -f "$FIXTURE_PREFIX/game-ran"
[ "$(cat "$FIXTURE_PREFIX/$save")" = 'Cloud fixture' ]
[ "$(cat "$FIXTURE_PREFIX/$dll")" = 'Hadron module' ]
diff -r "$work/expected" "$base/pfx"
[ "$(cat "$base/notproton-build")" = '27.0.0.41303-fex' ]
[ "$(cat "$base/notproton-healthy")" = healthy ]
[ "$(cat "$base/notproton-run.log")" = 'test log' ]
[ ! -e "$base/hadron-run.log" ] && [ -s "$base/smm-hadron/hadron-run.log" ]
echo 'PASS released Hadron helper and game paths, separate FEX modules, Cloud-file fixture and preserved Default state'
