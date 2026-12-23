#!/bin/sh
# Builds one Bevy example for one web backend: buildBevy.sh <webgpu|webgl> <dest> <example> <page name>
# BEVY_SRC is a Bevy checkout that holds the patches of tests/bench/bevyBase (1800x1080, no MSAA).
# Needs the wasm32-unknown-unknown target, the wasm-bindgen that Bevy's Cargo.lock names, and emsdk's wasm-opt, which
# gives Bevy the pass that emcc gives Void: without it the file keeps its function names and is several times larger.
set -e
backend=$1; dest=$2; example=$3; name=$4; here=$(cd "$(dirname "$0")" && pwd)
: "${BEVY_SRC:?BEVY_SRC names no Bevy checkout}"
mkdir -p "$dest/assets/branding" "$dest/assets/shaders"; dest=$(cd "$dest" && pwd)
PATH="$HOME/.cargo/bin:$PATH"; export PATH
cd "$BEVY_SRC"
grep -q bevymark_args examples/stress_tests/bevymark.rs || patch -p1 < "$here/birds/bevymarkArgs.patch"
case $backend in webgpu) features="--features webgpu" ;; webgl) features="" ;; *) echo "no backend $backend"; exit 1 ;; esac
cargo build --release --locked --jobs "${BEVY_JOBS:-4}" --target wasm32-unknown-unknown --example "$example" $features
wasm-bindgen --target web --no-typescript --out-name "$name" --out-dir "$dest" "target/wasm32-unknown-unknown/release/examples/$example.wasm"
"${EMSDK_DIR:-$HOME/projects/emsdk}/upstream/bin/wasm-opt" -O3 --all-features --strip-debug --strip-producers "$dest/${name}_bg.wasm" -o "$dest/${name}_bg.wasm"
cp assets/branding/icon.png "$dest/assets/branding/"
[ "$example" != shader_material_2d ] || cp assets/shaders/custom_material_2d.wgsl assets/shaders/custom_material_import.wgsl "$dest/assets/shaders/"
