#!/bin/sh
# Build inputs are two exact public commits. Package the UI without any CrossOver runtime.
set -eu
cd "$(dirname "$0")/.."
base=$PWD
source_dir=${SMM_NOTPROTON_SOURCE:-$base/.build/source-notproton-1.3.3}
dobby_dir=${SMM_DOBBY_SOURCE:-$base/.build/source-dobby}
np=afbe97f124e0089573dceffafc166545efd0b895
dobby=5dfc8546954ce3b3198132ab13fddb89ee92cdd7
mkdir -p .build
checkout() {
    if [ ! -d "$1/.git" ]; then
        git init -q "$1"
        git -C "$1" fetch -q --depth 1 "$2" "$3"
        git -C "$1" checkout -q --detach FETCH_HEAD
    fi
    test "$(git -C "$1" rev-parse HEAD)" = "$3"
}
checkout "$source_dir" https://github.com/NotProtonNot/NotProton.git "$np"
work="$base/.build/steam-provider-source"
mkdir -p "$work"
git -C "$source_dir" archive "$np" Makefile dylib vendor signatures LICENSE NOTICE | tar -xf - -C "$work"
(cd "$work" && patch -s -F0 -p1 < "$base/Provider/manager.patch")
python3 - "$base/Provider/hadron-options.js" "$work/dylib/feats/smm_hadron_options.h" <<'PY'
import json, sys
from pathlib import Path
Path(sys.argv[2]).write_text("#define SMM_HADRON_OPTIONS " + json.dumps(Path(sys.argv[1]).read_text()) + "\n")
PY
if [ "${1:-}" = --fixtures ]; then exit 0; fi
checkout "$dobby_dir" https://github.com/jmpews/Dobby.git "$dobby"
mkdir -p "$work/vendor/dobby"
git -C "$dobby_dir" archive "$dobby" | tar -xf - -C "$work/vendor/dobby"
(cd "$work" && CMAKE_POLICY_VERSION_MINIMUM=3.5 make dobby && make -j "$(sysctl -n hw.ncpu)" dylib)
dest="$base/.build/steam-provider"
mkdir -p "$dest"
cp "$work/out/notproton.dylib" "$dest/notproton.dylib"
cp "$work/signatures/macos.arm64/1790904859.json" "$dest/profile.json"
cp "$work/dylib/feats/compat_run.sh" "$dest/crossover-run"
cp "$work/LICENSE" "$dest/COPYING"
cp "$base/Provider/NOTICE.md" "$dest/NOTICE.md"
# Ship corresponding source, including the build inputs, changes and dependency notices.
mkdir -p "$work/smm/Provider" "$work/smm/scripts"
cp "$base"/Provider/* "$work/smm/Provider"
cp "$base/scripts/prepare-provider.sh" "$work/smm/scripts/"
(cd "$work" && tar -czf "$dest/source.tar.gz" Makefile dylib vendor signatures LICENSE NOTICE smm)
