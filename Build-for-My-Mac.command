#!/bin/bash
# Open the resulting test app without replacing any copy in Applications.
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "Build this on an Apple Silicon Mac." >&2
    exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Install Apple's Command Line Tools for Xcode, then open this file again." >&2
    exit 1
fi
if [[ -f .build/steam-provider/source.tar.gz && -f .build/crossover-import-source/selected/CrossOverImporter.swift && -f .build/bridgeplay-source/selected/BridgeplaySetup.swift ]]; then
    SMM_PROVIDER_BUILT=1 SMM_IMPORTER_SOURCES_READY=1 SMM_BRIDGEPLAY_SOURCES_READY=1 sh scripts/package.sh
else
    sh scripts/package.sh
fi
version=$(cat VERSION)
folder=$(mktemp -d "$PWD/dist/test-app.XXXXXX")
/usr/bin/ditto -xk "dist/SteamMacManager-$version-arm64.zip" "$folder"
/usr/bin/codesign --verify --strict "$folder/Steam Mac Manager.app"
/usr/bin/open -R "$folder/Steam Mac Manager.app"
/usr/bin/open "$folder/Steam Mac Manager.app"
