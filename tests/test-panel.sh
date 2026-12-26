#!/bin/sh
set -eu
source_dir=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
plugins="$work/profile/Library/Application Support/notproton/plugins"
mkdir -p "$plugins"
cp Resources/adapter/plugins/*.conf "$plugins/"
cat > "$plugins/stock-scope.conf" <<'CONF'
[NOTPROTON_ENV_SMM_TEST_FEX]
label = Scoped FEX plugin
tools = notproton-fex-41303
env = SMM_TEST_FEX=1

[NOTPROTON_ENV_SMM_TEST_ROSETTA]
label = Scoped Rosetta plugin
tools = notproton-rosetta-*
env = SMM_TEST_ROSETTA=1
CONF
cc -D_GNU_SOURCE -O1 -I"$source_dir" -I"$source_dir/dylib" tests/panel-fixture.c \
    "$source_dir/dylib/feats/conf.c" "$source_dir/dylib/feats/defaults.c" "$source_dir/dylib/util/file.c" -o "$work/panel"
node tests/test-panel.js "$source_dir" "$work/panel" "$work/profile"
