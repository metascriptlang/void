#!/bin/sh
# Void's web host views (docs/EMBED.md "Web"): src/examples/webViews.ms built for both browser
# backends, and its --target=js twin webViewsWeb.jms for both, then started, stopped and started again on a second canvas in one document by
# scripts/webViews.mjs in headless Chrome. The same script then types into the window of
# tests/web/textFocus.ms, built for the same four.
#
#   sh scripts/webViews.sh          build, then run both backends
#   sh scripts/webViews.sh --run    run what out/webViews already holds
set -e
cd "$(dirname "$0")/.."
PORT="${VOID_WEB_PORT:-8761}"
OUT=out/webViews
CHROME="${CHROME:-$(node scripts/chromePath.mjs)}"
export CHROME

[ -x "$CHROME" ] || { echo "SKIP webViews: no Chrome at $CHROME"; exit 0; }
command -v python >/dev/null || { echo "SKIP webViews: no python to serve $OUT"; exit 0; }

mkdir -p out
if [ "${1:-}" != "--run" ]; then
	VOID_WEB_ENTRY=src/examples/webViews.ms VOID_WEB_JS_ENTRY=src/examples/webViewsWeb.jms VOID_WEB_DEST="$OUT" \
		VOID_WEB_PRELOAD="--preload-file assets/test.png" VOID_WEB_JS_ASSETS= \
		sh scripts/build-web.sh > "$OUT.build.log" 2>&1 \
		|| { echo "FAIL webViews: the entry does not build — see $OUT.build.log"; exit 1; }
	for backend in wgpu gl; do cp tests/web/views.html "$OUT/$backend/views.html"; done
	for backend in js-wgpu js-gl; do
		cp tests/web/views.html "$OUT/$backend/views.html"
		mv "$OUT/$backend/webViewsWeb.js" "$OUT/$backend/webViews.js"
	done
	VOID_WEB_ENTRY=tests/web/textFocus.ms VOID_WEB_JS_ENTRY=tests/web/textFocus.ms VOID_WEB_DEST="$OUT" \
		VOID_WEB_PRELOAD= VOID_WEB_JS_ASSETS= \
		sh scripts/build-web.sh > "$OUT.typing.log" 2>&1 \
		|| { echo "FAIL webViews: tests/web/textFocus.ms does not build — see $OUT.typing.log"; exit 1; }
	for backend in wgpu gl js-wgpu js-gl; do cp tests/web/textFocus.html "$OUT/$backend/"; done
	root=$(pwd)
	outside=$(mktemp -d)
	if (. "${EMSDK_DIR:-$HOME/projects/emsdk}/emsdk_env.sh" >/dev/null 2>&1; cd "$outside" && "${MSC:-msc}" build "$root/src/examples/webViews.ms" --os=emcc -d:webgl2 \
		--output="$outside/webViews.js" > "$root/$OUT.outside.log" 2>&1); then
		echo "PASS webViews builds from outside the repo"
	else
		echo "FAIL webViews does not build from outside the repo — see $OUT.outside.log"
	fi
	rm -rf "$outside"
fi

( exec python scripts/serveDir.py "$PORT" "$OUT" > /dev/null 2>&1 ) &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
sleep 2
node scripts/webViews.mjs "http://127.0.0.1:$PORT" wgpu gl js-wgpu js-gl
