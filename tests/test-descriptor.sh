#!/bin/sh
set -eu
source_dir=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cc "$source_dir/dylib/feats/conf.c" "$source_dir/dylib/tests/confdump.c" "$source_dir/dylib/util/file.c" -lm -o "$work/confcheck"
mkdir "$work/variants"
cp -R Resources/adapter/plugins "$work/plugins"
"$work/confcheck" "$work" > "$work/actual"
if grep -q '^!' "$work/actual"; then cat "$work/actual"; exit 1; fi
awk -F '\t' '$2=="tools" && $3=="smm-proton-hadron" {n++} END {exit n!=0}' "$work/actual"
awk -F '\t' '$2=="tools" && $3=="smm-proton-hadron-*" {n++} END {exit n!=4}' "$work/actual"
awk -F '\t' '$2=="tools" && $3=="smm-proton-bridgeplay-*" {n++} END {exit n!=3}' "$work/actual"
awk -F '\t' '$2=="tools" && $3=="smm-proton-protium-*" {n++} END {exit n!=8}' "$work/actual"
echo 'PASS four Hadron controls and three Bridgeplay and eight Protium controls scoped by the released parser'
