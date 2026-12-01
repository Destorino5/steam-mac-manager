#!/bin/sh
set -eu
arch=arm64
if [ "${2:-}" = native ]; then arch=$(uname -m); fi
work=$(mktemp -d "${TMPDIR:-/tmp}/smm-launch.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
xcrun clang -arch "$arch" -mmacosx-version-min=14.0 -O2 -Wall -Wextra -Werror -c Helpers/ManagedChild.c -o "$work/managed-child.o"
xcrun swiftc "$work/managed-child.o" -import-objc-header Helpers/ManagedChild.h -swift-version 5 -O -parse-as-library -target "$arch-apple-macos14.0" \
    Sources/Integration.swift Sources/Catalog.swift Sources/NotProtonComponents.swift Sources/BridgeplayBuild.swift Sources/ProtiumVersions.swift Sources/Prefixes.swift Sources/HadronVersions.swift Sources/HadronDiskImage.swift Sources/DefaultState.swift Sources/HoloCureSaves.swift Sources/SaveLocations.swift Sources/LocalGameSaves.swift \
    Sources/FEXRegistry.swift Sources/FEXCheck.swift Sources/FEXTool.swift Sources/SteamProvider.swift Sources/SteamMigration.swift Sources/PrivateCrossOver.swift Sources/SteamChoices.swift Sources/SteamChoiceRegistration.swift Helpers/FEXRunner.swift -o "$1"
/usr/bin/codesign --force --sign - "$1"
/usr/bin/codesign --verify --strict "$1"
