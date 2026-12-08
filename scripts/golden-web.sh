#!/bin/sh
# Guardrail 9 for WebGL2 (docs/TESTING.md): the golden runner built for the browser, every scene
# captured in headless Chrome through scripts/webGolden.mjs, judged against the D3D11 goldens
# under the cross-backend bound. --wgpu does the same on WebGPU (out/golden/webgpu). --js builds
# the --target=js runner instead (tests/golden/runnerWeb.jms), captures into out/golden/js-<api>
# and judges it equal, byte for byte, to the wasm captures of the same API, so run the wasm pass first.
#
#   sh scripts/golden-web.sh [--wgpu]                  build, capture, compare
#   sh scripts/golden-web.sh [--wgpu] --compare        compare what is already captured
#   sh scripts/golden-web.sh [--wgpu] --js [--compare] the same for the JS runner against the wasm captures
#   sh scripts/golden-web.sh [--wgpu] prim/ snap/x     only the rows whose name starts with one of these
#
# The capture stops at the first three scenes in a row that throw alike or time out (webGolden.mjs),
# and a failed capture prints the end of out/golden-web-<set>-capture.log.
set -e
cd "$(dirname "$0")/.."
MSC="${MSC:-msc}"
. scripts/goldenDefines.sh
PORT="${VOID_WEB_PORT:-8741}"
OUT=out/web-golden
mkdir -p "$OUT"

API=webgl2
WEB=gl
JS=0
COMPARE_ONLY=0
filters=""
for arg in "$@"; do
	case "$arg" in
		--wgpu) API=webgpu; WEB=wgpu ;;
		--js) JS=1 ;;
		--compare) COMPARE_ONLY=1 ;;
		-*) echo "golden-web.sh: unknown flag $arg" >&2; exit 2 ;;
		*) filters="$filters $arg" ;;
	esac
done
if [ "$JS" = 1 ]; then
	CAPTURED="js-$API"
	SERVE="$OUT/js-$WEB"
	PAGE=runnerJs.html
else
	CAPTURED="$API"
	SERVE="$OUT/$WEB"
	PAGE=runner.html
fi

if [ "$COMPARE_ONLY" = 0 ]; then
	rm -rf "$SERVE" "out/golden/$CAPTURED"
	if [ "$JS" = 1 ] && [ -n "${VOID_GOLDEN_JS_BUNDLE:-}" ]; then
		# msc's bundle of the runner emitted elsewhere, by a compiler this host does not have; shipped as
		# build-web.sh ships one.
		mkdir -p "$SERVE"
		sh scripts/jsMinify.sh "$VOID_GOLDEN_JS_BUNDLE" "$SERVE/runnerWeb.js" > out/golden-web-js-build.log 2>&1 \
			|| { echo "FAIL the JS runner does not minify — see out/golden-web-js-build.log"; exit 1; }
	elif [ "$JS" = 1 ]; then
		VOID_WEB_JS_ENTRY=tests/golden/runnerWeb.jms VOID_WEB_DEST="$OUT" VOID_WEB_BACKENDS="js-$WEB" \
			VOID_WEB_MSCFLAGS="${VOID_WEB_MSCFLAGS-$GOLDEN_DEFINES}" VOID_WEB_JS_ASSETS="" \
			sh scripts/build-web.sh > out/golden-web-js-build.log 2>&1 \
			|| { echo "FAIL the JS runner does not build — see out/golden-web-js-build.log"; exit 1; }
	fi
	if [ "$JS" = 1 ]; then
		# The page fetches every file a scene may read, at the path the scene names.
		files="$(find assets tests/fonts -type f \( -name '*.ttf' -o -name '*.otf' -o -name '*.png' \) | sort)"
		for f in $files; do mkdir -p "$SERVE/$(dirname "$f")"; cp "$f" "$SERVE/$f"; done
		printf '%s\n' $files | node -e 'process.stdout.write(JSON.stringify(require("fs").readFileSync(0, "utf8").split("\n").filter(Boolean)))' \
			> "$SERVE/assets.json"
	else
		VOID_WEB_ENTRY=tests/golden/runner.ms VOID_WEB_DEST="$OUT" VOID_WEB_BACKENDS="$WEB" \
			VOID_WEB_MSCFLAGS="${VOID_WEB_MSCFLAGS-$GOLDEN_DEFINES}" \
			VOID_WEB_PRELOAD="--preload-file assets --preload-file tests/fonts" VOID_WEB_LOGDIR=out \
			sh scripts/build-web.sh > out/golden-web-build.log 2>&1 \
			|| { echo "FAIL the web runner does not build — the end of out/void_web_$WEB.log:"
				grep -v 'circular import' "out/void_web_$WEB.log" | tail -n 15 | sed 's/^/      /'; exit 1; }
	fi
	cp "tests/golden/web/$PAGE" "$SERVE/$PAGE"

	( exec python scripts/serveDir.py "$PORT" "$SERVE" > /dev/null 2>&1 ) &
	server=$!
	trap 'kill "$server" 2>/dev/null || true' EXIT
	sleep 2
	LOG="out/golden-web-$CAPTURED-capture.log"
	rm -f "$OUT/capture.status"
	# shellcheck disable=SC2086
	{ status=0; node scripts/webGolden.mjs "http://127.0.0.1:$PORT/$PAGE" "$CAPTURED" $filters || status=$?
		echo "$status" > "$OUT/capture.status"; } \
		| tee "$LOG" | grep -E '^(RENDERER|FAIL|SKIP|EXCEPTION|ABORT|TIMES|captured |  \| )' || true
	if [ "$(cat "$OUT/capture.status")" != 0 ]; then
		echo "FAIL the capture stopped — the end of $LOG:"
		tail -n 25 "$LOG" | sed 's/^/      /'
		exit 1
	fi
fi

rm -f out/goldenCompare.exe
"$MSC" build tests/golden/compare.ms --output=out/goldenCompare.exe > out/golden-web-compare-build.log 2>&1 \
	|| { echo "FAIL the comparator does not build — see out/golden-web-compare-build.log"; exit 1; }
export VOID_SCENES="$filters"
if [ "$JS" = 1 ]; then
	VOID_CONFORM="$CAPTURED" VOID_SAME_AS="$API" out/goldenCompare.exe > "out/golden-web-$CAPTURED-compare.log" 2>&1 || true
else
	VOID_CONFORM="$CAPTURED" out/goldenCompare.exe > "out/golden-web-$CAPTURED-compare.log" 2>&1 || true
fi
grep -E '^(FAIL|golden |pass rate)' "out/golden-web-$CAPTURED-compare.log"
