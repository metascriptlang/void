#!/bin/sh
# Where a browser frame's main-thread time goes, per flow (walk, layout, shaping, upload), for the
# same bench scene built as wasm and as a --target=js bundle, on both browser backends
# (docs/WEB-JS.md "CPU per flow"). Each run samples the whole page with Chrome's profiler through
# scripts/webBench.mjs; the wasm build keeps its function names (--profiling-funcs) and the JS
# bundle is not minified, so both name their modules the same way.
#
#   sh scripts/webFlows.sh [Scene ...]     default: Editor EditorTyping
set -e
cd "$(dirname "$0")/.."
MSC="${MSC:-msc}"
OUT=out/flows
SCENES="${*:-Editor EditorTyping}"
export CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
mkdir -p "$OUT/logs"

for scene in $SCENES; do
	VOID_WEB_ENTRY="tests/bench/bench$scene.ms" VOID_WEB_DEST="$OUT/wasm" VOID_WEB_BACKENDS="wgpu gl" \
		VOID_WEB_MSCFLAGS="--release" VOID_WEB_LOGDIR="$OUT/logs" \
		VOID_WEB_PRELOAD="--preload-file assets --preload-file tests/fonts --profiling-funcs" \
		sh scripts/build-web.sh > "$OUT/logs/wasm$scene.log" 2>&1 \
		|| { echo "FAIL wasm $scene does not build — see $OUT/logs/wasm$scene.log"; exit 1; }
	for pair in wgpu:webgpu gl:webgl2; do
		backend="${pair%%:*}"
		dir="$OUT/js/$backend"
		mkdir -p "$dir"
		"$MSC" build "tests/bench/bench${scene}Web.jms" --target=js "-d:${pair#*:}" --release \
			--output="$dir/bench$scene.js" > "$OUT/logs/js$scene-$backend.log" 2>&1 \
			|| { echo "FAIL js $scene $backend does not build — see $OUT/logs/js$scene-$backend.log"; exit 1; }
		cp assets/test.png assets/font.ttf tests/fonts/NotoColorEmoji-subset.ttf "$dir/"
	done
done

for scene in $SCENES; do
	for backend in wgpu gl; do
		for kind in wasm js; do
			echo "== $kind $backend $scene"
			BENCH_JS=$([ "$kind" = js ] && echo 1 || echo 0) BENCH_PROFILE="$OUT/$kind-$backend-$scene.cpuprofile" \
				node scripts/webBench.mjs "$backend" "$OUT/$kind/$backend/bench$scene.exe" \
				| grep -E '\.(flow\.[a-z]+|firstPaint|present|frameWork)\.ms |^(FAIL|EXCEPTION)'
		done
	done
done
