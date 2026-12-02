#!/bin/sh
# Rebuild the kit's provider from its complete patched sources and pinned Dobby checkout.
set -eu
cd "$(dirname "$0")/.."
base=$PWD
work=$(mktemp -d "$base/.build/provider.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
tar -xzf .build/provider-input.tar.gz -C "$work"
for source in Provider/* scripts/prepare-provider.sh; do cmp "$source" "$work/smm/$source"; done
PATH="$base/.build/kit-cmake/bin:$PATH"
export PATH
(cd "$work" && CMAKE_POLICY_VERSION_MINIMUM=3.5 make dobby && make -j "$(sysctl -n hw.ncpu)" dylib)
dest="$base/.build/steam-provider"
mkdir -p "$dest"
cp "$work/out/notproton.dylib" "$dest/notproton.dylib"
cp "$work/signatures/macos.arm64/1790904859.json" "$dest/profile.json"
cp "$work/dylib/feats/compat_run.sh" "$dest/crossover-run"
cp "$work/LICENSE" "$dest/COPYING"
cp Provider/NOTICE.md "$dest/NOTICE.md"
cp .build/provider-input.tar.gz "$dest/source.tar.gz"
