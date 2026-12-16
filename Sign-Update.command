#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -s)" == Darwin ]] || { echo "Run this on your Mac." >&2; exit 1; }
sh scripts/prepare-sparkle.sh
account=io.github.destorino5.SteamMacManager
version=$(cat VERSION)
archive="$PWD/dist/SteamMacManager-$version-arm64.zip"
[[ -f "$archive" ]] || { echo "Run Build-for-My-Mac.command first." >&2; exit 1; }
(cd dist && /usr/bin/shasum -a 256 -c "${archive##*/}.sha256")
key=$(.build/sparkle/bin/generate_keys --account "$account" -p)
signature=$(.build/sparkle/bin/sign_update --account "$account" -p "$archive")
.build/sparkle/bin/sign_update --account "$account" --verify "$archive" "$signature"
python3 scripts/prepare-update.py "$archive" "$key" "$signature"
feed="${archive%.zip}.appcast.xml"
.build/sparkle/bin/sign_update --account "$account" "$feed"
.build/sparkle/bin/sign_update --account "$account" --verify "$feed"
printf '\nSigned update feed: %s\nWith the precompiled SigningKit, return just the XML. Keep the matching ZIP and checksum unchanged.\n' "$feed"
/usr/bin/open -R "$feed"
