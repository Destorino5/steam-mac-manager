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
# Exercise the prefix prompt against the released shell function without a display or game.
unzip -p "$zip" 'NotProton.app/Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/run' > "$tmp/crossover-run"
patch -s "$tmp/crossover-run" < Provider/crossover-prefix.patch
sh -n "$tmp/crossover-run"
sed -n '/^rebuild_prefix() {/,/^}/p' "$tmp/crossover-run" > "$tmp/prompt"
cat >> "$tmp/prompt" <<'PROMPT'
verb=waitforexitandrun
np_support=$1
osascript() { cat >/dev/null; printf '%s\n' "$SMM_TEST_ANSWER"; }
open() { printf '%s\n' "$*" > "$np_support/opened"; }
prepare_prefix_directory() { touch "$np_support/continued"; }
rebuild_prefix "Prefix" "Reason" "${2:-}"
PROMPT
if SMM_TEST_ANSWER=Cancel sh "$tmp/prompt" "$tmp"; then exit 1; fi
test ! -e "$tmp/opened" && test ! -e "$tmp/continued"
if SMM_TEST_ANSWER='Open Steam Mac Manager' sh "$tmp/prompt" "$tmp"; then exit 1; fi
test "$(cat "$tmp/opened")" = '-b io.github.destorino5.SteamMacManager'
SMM_TEST_ANSWER=Continue sh "$tmp/prompt" "$tmp" Continue
test -e "$tmp/continued"
echo 'PASS released CrossOver prefix prompt, cancel, open SMM and optional continuation'
if [ "$(uname)" = Darwin ]; then
    /usr/bin/ditto -xk "dist/SteamMacManager-$(cat VERSION)-arm64.zip" "$tmp"
    tool="$tmp/Steam Mac Manager.app/Contents/Helpers/CrossOverImporter"
    /usr/bin/lipo "$tool" -verify_arch arm64
    /usr/bin/codesign --verify --strict "$tool"
    if [ "$(uname -m)" != arm64 ]; then
        # Keep the distributed arm64 helper intact. Execute the same selected
        # sources natively only inside this disposable extracted app.
        xcrun swiftc -swift-version 5 -enable-bare-slash-regex -parse-as-library \
            .build/crossover-import-source/selected/*.swift -o "$tool"
        /usr/bin/codesign --force --sign - "$tool"
        echo 'Intel runner: packaged arm64 helper verified; exercising identical importer sources natively'
    fi
    "$tool" check-package "$zip"
    python3 tests/notproton-update-fixtures.py "$zip" "$tmp"
    test_tool="$tmp/Steam Mac Manager.app/Contents/Helpers/ComponentPackageChecks"
    xcrun swiftc -swift-version 5 -enable-bare-slash-regex -parse-as-library -D SMM_COMPONENT_TESTS \
        .build/crossover-import-source/selected/*.swift tests/ComponentPackageChecks.swift -o "$test_tool"
    "$test_tool" "$tmp/test support" "$tmp" "$zip"
    unzip -qo "$zip" 'NotProton.app/Contents/Resources/NotProtonApp_NotProtonApp.bundle/*' -d "$tmp"
    "$tool" check-local "$tmp/NotProton.app"
    printf 'changed' >> "$tmp/NotProton.app/Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload/iconmaker"
    if "$tool" check-local "$tmp/NotProton.app"; then exit 1; fi
    touch "$tmp/bad.zip"
    if "$tool" check-package "$tmp/bad.zip"; then exit 1; fi
    mkdir "$tmp/Unknown.app"
    if "$tool" check-app "$tmp/Unknown.app"; then exit 1; fi
    echo 'PASS importer, verified public components, corrupt ZIP and unknown app refusals'
fi
