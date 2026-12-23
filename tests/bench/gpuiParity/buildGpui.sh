#!/bin/bash
# Build the GPUI side, on the Mac or in Git Bash on Windows. Run from a void tree root; needs ~/work/gpui-a923622, zed-industries/gpui at a923622dad256b17ee2b95f64d7d847f510754cd.
# Stages the crate + the two fonts under ~/work/gpui-parity in the tree's own layout, so the include_bytes paths hold.
set -e
src=tests/bench/gpuiParity/gpui
dst=$HOME/work/gpui-parity
mkdir -p "$dst/assets" "$dst/tests/fonts"
mkdir -p "$dst/$src"; rm -rf "$dst/$src/src"; cp -R "$src/Cargo.toml" "$src/src" "$dst/$src/"
cp assets/font.ttf "$dst/assets/"; cp tests/fonts/cascadiaSubset.ttf "$dst/tests/fonts/"
cd "$dst/$src"
cp "$HOME/work/gpui-a923622/Cargo.lock" "$HOME/work/gpui-a923622/rust-toolchain.toml" .
PATH=$HOME/.cargo/bin:$PATH exec cargo build --release
