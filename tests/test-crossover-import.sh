#!/bin/sh
# Use the actual upstream package and native importer with no CrossOver or live Steam.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
zip=${SMM_COMPONENT_ZIP:-$tmp/NotProton.zip}
if [ ! -f "$zip" ]; then
    curl -fsSL --retry 2 -o "$zip" https://github.com/NotProtonNot/NotProton/releases/download/v1.2.9/NotProton.zip
fi
python3 tests/check-crossover-package.py "$zip"
if [ "$(uname)" = Darwin ]; then
    /usr/bin/ditto -xk "dist/SteamMacManager-$(cat VERSION)-arm64.zip" "$tmp"
    tool="$tmp/Steam Mac Manager.app/Contents/Helpers/CrossOverImporter"
    "$tool" check-package "$zip"
    touch "$tmp/bad.zip"
    if "$tool" check-package "$tmp/bad.zip"; then exit 1; fi
    mkdir "$tmp/Unknown.app"
    if "$tool" check-app "$tmp/Unknown.app"; then exit 1; fi
    echo 'PASS native packaged importer, verified public components, corrupt ZIP and unknown app refusals'
fi
