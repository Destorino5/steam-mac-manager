#!/bin/bash
# Publisher-only helper. The private key stays in the Mac login Keychain.
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -s)" == Darwin ]] || { echo "Run this on your Mac." >&2; exit 1; }
sh scripts/prepare-sparkle.sh
account=io.github.destorino5.SteamMacManager
.build/sparkle/bin/generate_keys --account "$account"
key=$(.build/sparkle/bin/generate_keys --account "$account" -p)
mkdir -p dist
printf '%s\n' "$key" > .build/update-public-key.txt
python3 scripts/write-app-info.py .build/update-key-check.plist
cp .build/update-public-key.txt dist/SMM-update-public-key.txt
printf '\nPublic key saved to %s\nThe private key remains in your login Keychain.\n' "$PWD/dist/SMM-update-public-key.txt"
/usr/bin/open -R "$PWD/dist/SMM-update-public-key.txt"
