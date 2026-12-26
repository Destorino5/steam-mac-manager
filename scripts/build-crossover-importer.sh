#!/bin/sh
# Compile only the licensed runner and bridge preparation portions of the pinned upstream release.
set -eu
cd "$(dirname "$0")/.."
src=${SMM_NOTPROTON_SOURCE:-$PWD/.build/source-notproton-1.3.3}
rev=afbe97f124e0089573dceffafc166545efd0b895
out=$1
kit=$PWD/.build/crossover-import-source
prepare_sources() {
    mkdir -p "$kit/original" "$kit/selected"
    git -C "$src" archive "$rev" app/Sources/NotProtonApp/Model app/Sources/NotProtonApp/Support LICENSE NOTICE | tar -xf - -C "$kit/original"
    orig=$kit/original/app/Sources/NotProtonApp
    models='BridgePayload CrossOverLicense CrossOverSource InstallPayload NtdllPatcher RunnerPatcher SupportedRunner ValveFetcher ValvePackageManifest'
    for name in $models; do cp "$orig/Model/$name.swift" "$kit/selected/"; done
    for name in AtomicReplace Clean Digest FileLock PinnedDownload Shell StepFailure SupportPaths; do cp "$orig/Support/$name.swift" "$kit/selected/"; done
    # The previous verified bridge predates the ARM64 Windows builtin. Keep all
    # upstream verification for the files that generation actually installed.
    sed '/static func verify(/,/return wrong/ {
        s/bridge: URL = SupportPaths.bridge/bridge: URL = SupportPaths.bridge, priorLayout: Bool = false/
        s/for builtin in builtins(in: root) {/for builtin in builtins(in: root) where !priorLayout || builtin.arch != "aarch64-windows" {/
    }' "$orig/Model/RunnerPatcher.swift" > "$kit/selected/RunnerPatcher.swift"
    # Swift 6.2 in Swift 5 language mode needs the result type on this nested flatMap.
    sed 's/flatMap { build in/flatMap { build -> [InstalledTool] in/' "$orig/Model/SupportedRunner.swift" > "$kit/selected/SupportedRunner.swift"
    # Keep original implementations, leaving out stock registration, removal and GUI-only actions.
    sed '/^struct WinePrefix:/,$d' "$orig/Model/PrefixStore.swift" > "$kit/selected/PrefixTypes.swift"
    sed '/^enum CompatToolList {/,$d' "$orig/Model/RunnerStore.swift" > "$kit/selected/RunnerStore.swift"
    sed -n '1,/static let step =/p; /    \/\/ Wine keeps a wineserver/,$p' "$orig/Model/RunnerInstaller.swift" > "$kit/selected/RunnerInstaller.swift"
    sed '/    var remedy: Remedy/,$d' "$orig/Support/WriteRefused.swift" > "$kit/selected/WriteRefused.swift"
    echo '}' >> "$kit/selected/WriteRefused.swift"
    cp Sources/NotProtonComponents.swift Helpers/ComponentPackage.swift Helpers/CrossOverImporter.swift "$kit/selected/"
    cp scripts/build-crossover-importer.sh "$kit/"
}
if [ "${2:-}" != --prepared ]; then prepare_sources; fi
if [ "${2:-}" = --sources ]; then exit 0; fi
xcrun swiftc -swift-version 5 -enable-bare-slash-regex -O -parse-as-library -target arm64-apple-macos15.0 "$kit"/selected/*.swift -o "$out"
/usr/bin/codesign --force --sign - "$out"
/usr/bin/codesign --verify --strict "$out"
