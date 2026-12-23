#!/bin/bash
# Build the GPUI side, on the Mac or in Git Bash on Windows. Run from a void tree root; needs ~/work/gpui-a923622, zed-industries/gpui at a923622dad256b17ee2b95f64d7d847f510754cd.
# `buildGpui.sh web <dest> <page name>` builds it for a browser page of bench/web instead: it needs the pinned toolchain's
# wasm32-unknown-unknown target, the wasm-bindgen (or WASM_BINDGEN) that GPUI's Cargo.lock names, and emsdk's wasm-opt, the pass emcc gives Void.
# Stages the crate + the two fonts under ~/work/gpui-parity in the tree's own layout, so the include_bytes paths hold.
set -e
[ "$1" != web ] || { mkdir -p "$2"; dest=$(cd "$2" && pwd); name=$3; }
src=tests/bench/gpuiParity/gpui
dst=$HOME/work/gpui-parity
mkdir -p "$dst/assets" "$dst/tests/fonts"
mkdir -p "$dst/$src"; rm -rf "$dst/$src/src"; cp -R "$src/Cargo.toml" "$src/src" "$dst/$src/"
cp assets/font.ttf "$dst/assets/"; cp tests/fonts/cascadiaSubset.ttf "$dst/tests/fonts/"
cd "$dst/$src"
cp "$HOME/work/gpui-a923622/Cargo.lock" "$HOME/work/gpui-a923622/rust-toolchain.toml" .
PATH=$HOME/.cargo/bin:$PATH; export PATH
[ "$1" = web ] || exec cargo build --release
cargo build --release --target wasm32-unknown-unknown
"${WASM_BINDGEN:-wasm-bindgen}" --target web --no-typescript --out-name "$name" --out-dir "$dest" target/wasm32-unknown-unknown/release/current_gpui_bench.wasm
"${EMSDK_DIR:-$HOME/projects/emsdk}/upstream/bin/wasm-opt" -O3 --all-features --strip-debug --strip-producers "$dest/${name}_bg.wasm" -o "$dest/${name}_bg.wasm"
