#!/bin/sh
# Copy Valve's public bootstrap launcher into a disposable test directory.
set -eu
out=$1
tmp=$(mktemp -d)
mounted=0
cleanup() { if [ "$mounted" = 1 ]; then /usr/bin/hdiutil detach "$tmp/volume" >/dev/null || return; fi; rm -rf "$tmp"; }
trap cleanup EXIT
curl --fail --location --retry 3 --proto '=https' -o "$tmp/steam.dmg" https://cdn.akamai.steamstatic.com/client/installer/steam.dmg
mkdir "$tmp/volume"
/usr/bin/hdiutil attach -readonly -nobrowse -mountpoint "$tmp/volume" "$tmp/steam.dmg" >/dev/null
mounted=1
/usr/bin/codesign --verify --strict -R 'anchor apple generic and identifier "com.valvesoftware.steam" and certificate leaf[subject.OU] = "MXGJJ98X76"' "$tmp/volume/Steam.app"
/usr/bin/ditto "$tmp/volume/Steam.app" "$out"
