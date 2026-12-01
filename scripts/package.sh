#!/bin/sh
# Build the native app with Apple's command-line tools or Xcode.
set -eu
cd "$(dirname "$0")/.."
version=$(cat VERSION)
test -s "releases/v$version.md"
mkdir -p dist .build
work=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/Steam Mac Manager.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
sh scripts/build-fex-runner.sh "$app/Contents/Helpers/FEXRunner"
xcrun swiftc -swift-version 5 -O -parse-as-library -target arm64-apple-macos14.0 Sources/*.swift -o "$app/Contents/MacOS/SteamMacManager"
cp -R Resources/adapter "$app/Contents/Resources/"
if [ "${SMM_PROVIDER_BUILT:-0}" != 1 ]; then sh scripts/prepare-provider.sh; fi
if [ "${SMM_IMPORTER_SOURCES_READY:-0}" = 1 ]; then
    sh scripts/build-crossover-importer.sh "$app/Contents/Helpers/CrossOverImporter" --prepared
else
    sh scripts/build-crossover-importer.sh "$app/Contents/Helpers/CrossOverImporter"
fi
if [ "${SMM_BRIDGEPLAY_SOURCES_READY:-0}" = 1 ]; then
    sh scripts/build-bridgeplay-helper.sh "$app/Contents/Helpers/BridgeplaySetup" --prepared
else
    sh scripts/build-bridgeplay-helper.sh "$app/Contents/Helpers/BridgeplaySetup"
fi
tar -czf "$app/Contents/Resources/BridgeplaySetup-source.tar.gz" -C .build/bridgeplay-source selected build-bridgeplay-helper.sh LICENSE NOTICE
tar -czf "$app/Contents/Resources/CrossOverImporter-source.tar.gz" -C .build/crossover-import-source selected build-crossover-importer.sh original/LICENSE original/NOTICE
test -s .build/steam-provider/source.tar.gz
cp -R .build/steam-provider "$app/Contents/Resources/adapter/steam-provider"
adapter="$app/Contents/Resources/adapter/steam-provider"
prefix_patch="$PWD/Provider/crossover-prefix.patch"
(cd "$adapter" && patch -s -p1 < "$prefix_patch")
cp Provider/crossover-prefix.patch Provider/NOTICE.md "$adapter/"
xcrun clang -arch arm64 -mmacosx-version-min=14.0 -O2 -Wall -Wextra -Werror Helpers/HadronEntry.c Helpers/ManagedChild.c -o "$app/Contents/Resources/adapter/hadron-entry"
/usr/bin/codesign --force --sign - "$app/Contents/Resources/adapter/hadron-entry"
/usr/bin/codesign --verify --strict "$app/Contents/Resources/adapter/hadron-entry"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.destorino5.SteamMacManager</string>
<key>CFBundleName</key><string>Steam Mac Manager</string>
<key>CFBundleExecutable</key><string>SteamMacManager</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${version%%-*}</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
archive="SteamMacManager-$version-arm64.zip"
/usr/bin/ditto -c -k --keepParent "$app" "$work/$archive"
mv "$work/$archive" "dist/$archive"
(cd dist && shasum -a 256 "$archive" > "$archive.sha256")
