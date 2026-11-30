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
app="$tmp/volume/Steam.app"
/usr/bin/codesign --verify --strict "$app"
signature=$(/usr/bin/codesign -dvv "$app" 2>&1)
printf '%s\n' "$signature" | /usr/bin/grep -Fx 'TeamIdentifier=MXGJJ98X76'
printf '%s\n' "$signature" | /usr/bin/grep -Fx 'Identifier=com.valvesoftware.steam'
/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist"
/usr/bin/ditto "$app" "$out"
