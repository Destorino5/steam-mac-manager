#!/bin/bash
# Build and reveal the distributable app archive.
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
work=$(mktemp -d "${TMPDIR:-/tmp}/smm-save-checks.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != Sources/ManagerApp.swift ]]; then sources+=("$source"); fi
done
echo "Checking save handover and archive recovery in temporary test prefixes…"
xcrun swiftc -D SMM_CHECK_LOCAL_SAVES -swift-version 5 -parse-as-library "${sources[@]}" \
    tests/{CoreChecks,HoloCureSaveChecks,LocalSaveChecks}.swift -o "$work/check-local-saves"
"$work/check-local-saves"
bash tests/test-manager-features.sh
if [[ -f .build/provider-input.tar.gz ]]; then
    echo "Building the Steam compatibility panel for this Mac…"
    sh scripts/rebuild-kit-provider.sh
fi
if [[ -f .build/steam-provider/source.tar.gz && -f .build/crossover-import-source/selected/CrossOverImporter.swift && -f .build/bridgeplay-source/selected/BridgeplaySetup.swift ]]; then
    SMM_PROVIDER_BUILT=1 SMM_IMPORTER_SOURCES_READY=1 SMM_BRIDGEPLAY_SOURCES_READY=1 sh scripts/package.sh
else
    sh scripts/package.sh
fi
version=$(cat VERSION)
folder="$work/app"
/usr/bin/ditto -xk "dist/SteamMacManager-$version-arm64.zip" "$folder"
/usr/bin/codesign --verify --strict "$folder/Steam Mac Manager.app"
printf '\nBuilt %s\n' "$PWD/dist/SteamMacManager-$version-arm64.zip"
printf 'Checksum %s\n' "$PWD/dist/SteamMacManager-$version-arm64.zip.sha256"
/usr/bin/open -R "$PWD/dist/SteamMacManager-$version-arm64.zip"
