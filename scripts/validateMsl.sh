#!/usr/bin/env bash
# Relaxed math, as src/webgpu/metal/metal.m passes newLibraryWithSource; keep them in step.
set -u
dir="${1:?usage: validateMsl.sh <directory>}"
xcrun -sdk macosx -f metal > /dev/null 2>&1 || { echo "validateMsl: xcrun metal not found (macOS only)"; exit 2; }
count=$(find "$dir" -maxdepth 1 -name '*.metal' | grep -c .)
[ "$count" -gt 0 ] || { echo "validateMsl: no .metal file in $dir"; exit 2; }
accepts() {
	case "$1" in
		*.metal_ios.*) sdk=iphoneos ;;
		*) sdk=macosx ;;
	esac
	xcrun -sdk "$sdk" metal -fmetal-math-mode=relaxed -c "$1" -o "$1.air" > "$1.log" 2>&1 && return
	cat "$1.log"
	echo "validateMsl: metal refused $1 ($sdk)"
	return 255
}
export -f accepts
find "$dir" -maxdepth 1 -name '*.metal' -print0 | xargs -0 -P 6 -I{} bash -c 'accepts "$1"' accepts {} || exit 1
echo "validateMsl: metal accepted $count file(s) in $dir"
