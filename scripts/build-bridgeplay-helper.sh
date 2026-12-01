#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
base=$PWD
out=$1
revision=95be19aa542ab9b23f2197aebf0ed55cd8b35a97
src=${SMM_BRIDGEPLAY_SOURCE:-$base/.build/source-bridgeplay}
kit="$base/.build/bridgeplay-source"
d="$kit/selected"
prepare() {
    if [ ! -d "$src/.git" ]; then
        git init -q "$src"
        git -C "$src" fetch -q --depth 1 https://github.com/raymondchins/Bridgeplay.git "$revision"
        git -C "$src" checkout -q --detach FETCH_HEAD
    fi
    test "$(git -C "$src" rev-parse HEAD)" = "$revision"
    mkdir -p "$kit/selected"
    model="$src/app/Sources/BridgeplayApp/Model"
    support="$src/app/Sources/BridgeplayApp/Support"
    # Use the release's engine and asset preparation routines. The stock app, Steam setup,
    # global default writer, background agent and brand migration have no entry point here.
    for f in BridgePayload FreeEngine FreeEngineWinecx FreeEngineWinecxD3DMetal CrossOverSource CrossOverLicense InstallPayload NtdllPatcher RunnerPatcher ValveFetcher ValvePackageManifest; do
        cp "$model/$f.swift" "$d/"
    done
    for f in AtomicReplace Clean Digest FileLock MachOBuild PartDownload Shell SignedPin SupportPaths; do cp "$support/$f.swift" "$d/"; done
    cp "$src/app/Sources/BridgeplayUI/DownloadRate.swift" "$d/"
    sed '/^import BridgeplayUI$/d' "$support/PinnedDownload.swift" > "$d/PinnedDownload.swift"
    sed '/    var busyRunner: RunnerActivity?/d' "$support/StepFailure.swift" > "$d/StepFailure.swift"
    sed '/^struct FailureReport/,$d' "$support/WriteRefused.swift" > "$d/WriteRefused.swift"
    sed '/^struct WinePrefix:/,$d' "$model/PrefixStore.swift" > "$d/PrefixTypes.swift"
    sed '/^enum CompatToolList {/,$d' "$model/RunnerStore.swift" > "$d/RunnerStore.swift"
    sed -n '1,/static let step =/p; /    static func hasClone(/,$p' "$model/RunnerInstaller.swift" > "$d/RunnerInstaller.swift"
    sed 's/flatMap { build in/flatMap { build -> [InstalledTool] in/' "$model/SupportedRunner.swift" > "$d/SupportedRunner.swift"
    sed -n '/    static func freeBytes(/,/^    }/p; /    static func size(/,/^    }/p' "$model/SetupChecks.swift" > "$kit/storage-functions"
    { echo 'import Foundation'; echo 'enum SetupChecks {'; cat "$kit/storage-functions"; echo '}'; } > "$d/SetupChecks.swift"
    cp Helpers/BridgeplaySetup.swift Sources/BridgeplayBuild.swift "$d/"
    cp "$src/LICENSE" "$src/NOTICE" "$kit/"
    cp scripts/build-bridgeplay-helper.sh "$kit/"
}
if [ "${2:-}" != --prepared ]; then prepare; fi
if [ "${2:-}" = --sources ]; then exit 0; fi
xcrun swiftc -swift-version 5 -enable-bare-slash-regex -O -parse-as-library -target arm64-apple-macos15.0 "$d"/*.swift -o "$out"
/usr/bin/codesign --force --sign - "$out"
/usr/bin/codesign --verify --strict "$out"
