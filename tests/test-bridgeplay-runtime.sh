#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
store="$tmp/Library/Application Support/Steam Mac Manager/Bridgeplay"
helper=.build/bridgeplay-setup
sh scripts/build-bridgeplay-helper.sh "$helper"
mkdir -p "$tmp/Library/Application Support/notproton" "$tmp/Library/Application Support/Steam/config"
echo existing-stock > "$tmp/Library/Application Support/notproton/tools"
echo original > "$tmp/Library/Application Support/Steam/config/config.vdf"
curl -fsSL --retry 2 -o "$tmp/Bridgeplay.zip" https://github.com/raymondchins/Bridgeplay/releases/download/v0.7.73/Bridgeplay.zip
echo 'a2265c22a1421e413d8d224e593964f0626ee376379b2d86529e9ff2511df1db  Bridgeplay.zip' > "$tmp/checksum"
(cd "$tmp" && shasum -a 256 -c checksum)
for version in 11.17 11.15; do
    "$helper" stage "$store" "$version" "$tmp/Bridgeplay.zip"
    "$helper" verify "$store" "$version"
    build="$store/Builds/winecx-$version"
    data="$tmp/SteamLibrary/steamapps/compatdata/2420510/smm-bridgeplay"
    result=$(STEAM_COMPAT_DATA_PATH="$data" SMM_BRIDGEPLAY_SUPPORT="$build" "$build/tool/run" getcompatpath)
    test "$result" = "$data"
    test ! -e "$build/notproton.dylib"
    test -x "$build/appinfo"
done
# Exercise SMM's shipped Steam entry with the actual released WineCX launcher in a disposable library.
sh scripts/build-fex-runner.sh "$tmp/fex-runner" native
root="$tmp/Library/Application Support/Steam Mac Manager"
id=smm-proton-bridgeplay-latest
entry="$root/compatibilitytools.d/$id"
mkdir -p "$entry"
cp "$tmp/fex-runner" "$entry/run"
cat > "$entry/smm-choice.json" <<'JSON'
{"choice":{"engine":"bridgeplay","preview":false,"title":"SMM Bridgeplay WineCX Latest"},"hashes":{"compatibilitytool.vdf":"","toolmanifest.vdf":"","run":""}}
JSON
base="$tmp/Game Library/steamapps/compatdata/3590560"
test "$(STEAM_COMPAT_DATA_PATH="$base" STEAM_COMPAT_APP_ID=3590560 "$entry/run" getcompatpath)" = "$base/smm-bridgeplay"
test ! -e "$base/pfx"
python3 - "$helper" "$store" <<'PYTEST'
import fcntl, pathlib, subprocess, sys
store = pathlib.Path(sys.argv[2])
with (store / "Builds/winecx-11.17/use.lock").open() as lock:
    fcntl.flock(lock, fcntl.LOCK_SH)
    assert subprocess.run([sys.argv[1], "disable", store, "11.17"]).returncode != 0
PYTEST
"$helper" disable "$store" 11.17
test ! -e "$store/Builds/winecx-11.17"
"$helper" verify "$store" 11.15
"$helper" enable "$store" 11.17
"$helper" stage "$store" 11.17 "$tmp/no-such-archive"
test "$(cat "$tmp/Library/Application Support/notproton/tools")" = existing-stock
test "$(cat "$tmp/Library/Application Support/Steam/config/config.vdf")" = original
printf '%s\n' 'PASS both official WineCX runtimes, released launcher, checksums, preserved stock files and offline reactivation'
