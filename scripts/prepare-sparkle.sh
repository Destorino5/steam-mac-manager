#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
version=2.10.1
digest=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
archive="$PWD/.build/Sparkle-$version.tar.xz"
mkdir -p .build
if [ ! -f "$archive" ]; then
    download=$(mktemp "$PWD/.build/sparkle-download.XXXXXX")
    trap 'rm -f "$download"' EXIT
    curl -fL --retry 2 "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$download"
    printf '%s  %s\n' "$digest" "$download" | shasum -a 256 -c -
    mv "$download" "$archive"
    trap - EXIT
fi
printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -
# Re-extract from the verified archive instead of trusting a mutable cached framework.
stage=$(mktemp -d "$PWD/.build/sparkle-stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
tar -xf "$archive" -C "$stage" ./Sparkle.framework ./bin ./LICENSE
test -s "$stage/Sparkle.framework/Sparkle"
rm -rf .build/sparkle
mv "$stage" .build/sparkle
trap - EXIT
