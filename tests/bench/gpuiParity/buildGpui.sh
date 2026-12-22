#!/bin/bash
# Build the GPUI side on the Mac. Run from a void tree root; needs ~/work/gpui-a923622, zed-industries/gpui at a923622dad256b17ee2b95f64d7d847f510754cd.
# Stages the crate + the two fonts under ~/work/gpui-parity in the tree's own layout, so the include_bytes paths hold.
set -e
src=tests/bench/gpuiParity/gpui
dst=$HOME/work/gpui-parity
mkdir -p "$dst/tests/bench/gpuiParity" "$dst/assets" "$dst/tests/fonts"
rsync -a --delete --exclude target --exclude Cargo.lock "$src" "$dst/tests/bench/gpuiParity/"
cp assets/font.ttf "$dst/assets/"; cp tests/fonts/cascadiaSubset.ttf "$dst/tests/fonts/"
cd "$dst/$src"
cp "$HOME/work/gpui-a923622/Cargo.lock" "$HOME/work/gpui-a923622/rust-toolchain.toml" .
exec "$HOME/.cargo/bin/cargo" build --release
