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
base="$tmp/Game Library/steamapps/compatdata/2420510"
test "$(STEAM_COMPAT_DATA_PATH="$base" STEAM_COMPAT_APP_ID=2420510 "$entry/run" getcompatpath)" = "$base/smm-bridgeplay"
test ! -e "$base/pfx"
# Start a Windows program through the registered entry without requiring a Steam account.
python3 - "$entry/run" "$base" "$tmp" <<'PYWINE'
import os
from pathlib import Path
import subprocess
import sys

entry, base, tmp = map(Path, sys.argv[1:])
install = tmp / "Game Library/steamapps/common/SMM test"
client = tmp / "Library/Application Support/Steam"
install.mkdir(parents=True)
(client / "appcache").mkdir()
env = dict(os.environ, STEAM_COMPAT_DATA_PATH=str(base), STEAM_COMPAT_APP_ID=base.name,
           STEAM_COMPAT_INSTALL_PATH=str(install), STEAM_COMPAT_CLIENT_INSTALL_PATH=str(client))
env["SteamAppId"] = base.name
managed = base / "smm-bridgeplay"
source = base / "smm-hadron/pfx/drive_c/users/steamuser/AppData/Local/HoloCure/save_n.dat"
source.parent.mkdir(parents=True)
source.write_text("Hadron checkpoint")
for scope in ("Local", "LocalLow"):
    marker = base / "smm-hadron/pfx/drive_c/users/steamuser/AppData" / scope / "HoloCure/steam_autocloud.vdf"
    marker.parent.mkdir(parents=True, exist_ok=True)
    marker.write_text("Steam " + scope)
try:
    subprocess.run([entry, "runinprefix", "cmd.exe", "/d", "/c", r"type %LOCALAPPDATA%\HoloCure\save_n.dat>C:\smm-launch-check.txt"],
                   env=env, cwd=install, timeout=240, check=True)
    assert (managed / "pfx/drive_c/smm-launch-check.txt").read_text().strip() == "Hadron checkpoint"
    assert not (base / "pfx").exists()
    assert (base / "smm-local-saves/state.json").is_file()
except Exception:
    users = managed / "pfx/drive_c/users"
    if users.is_dir():
        for user in users.iterdir():
            checkpoint = user / "AppData/Local/HoloCure/save_n.dat"
            print(f"Fixture profile {user.name}: checkpoint={checkpoint.is_file()}", flush=True)
    log = managed / "bridgeplay-run.log"
    if log.is_file():
        print("\n".join(log.read_text(errors="replace").splitlines()[-60:]), flush=True)
    raise
print("PASS real Windows cmd.exe read the incoming Hadron checkpoint during its first registered WineCX launch")
PYWINE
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
