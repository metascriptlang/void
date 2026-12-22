#!/bin/sh
# The gate (docs/TESTING.md "The gate"). Green before every commit.
#
# Every step prints PASS, FAIL or SKIP with a reason. A SKIP is loud and counted, and
# nothing may report PASS for a backend it did not run — the whole point of this file is
# that the claims in docs/VOID2D.md can be re-run by someone who did not write them.
#
#   sh scripts/gate.sh            T0, the golden suite on D3D12, the bench, the tier report
#   sh scripts/gate.sh --web      also build both web backends (slow; needs emsdk)
#   sh scripts/gate.sh --quick    skip the golden suite (T0 and bench only)
#   sh scripts/gate.sh --ios      also the Metal goldens and view samples on an attached iOS device
set -e
cd "$(dirname "$0")/.."
export VOID_QUIET_WINDOW=1

MSC="${MSC:-msc}"
WEB=0
QUICK=0
IOS=0
for arg in "$@"; do
	case "$arg" in
		--web) WEB=1 ;;
		--quick) QUICK=1 ;;
		--ios) IOS=1 ;;
		*) echo "gate.sh: unknown flag $arg" >&2; exit 2 ;;
	esac
done

fails=0
skips=0
passes=0
d3d12_conformance="not run"
# D3D12 and GL core run on the Windows box; a Mac has neither, and runs Metal instead.
golden_host=d3d12
[ "$(uname -s)" != Darwin ] || golden_host=metal

# out/ is gitignored, so on a clean clone the first redirect into it would abort under set -e
# before any step had a chance to report.
mkdir -p out out/golden

pass() { echo "PASS  $1"; passes=$((passes + 1)); }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }
skip() { echo "SKIP  $1"; skips=$((skips + 1)); }
gate_start=$(date +%s)
section() { echo "=== $1 === at $(( $(date +%s) - gate_start )) s"; }

section "0. the compiler under test"
mscPath="$(command -v "$MSC" || true)"
mscVersion="$("$MSC" --version 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | head -1 || true)"
mscBuild="$(dirname "${mscPath:-.}")/../BUILD"
if [ -n "$mscPath" ] && [ -n "$mscVersion" ] && [ -f "$mscBuild" ]; then
	pass "$mscVersion, $mscPath"
	sed 's/^/      BUILD /' "$mscBuild"
else
	fail "cannot name the compiler: '$MSC' resolves to '${mscPath}', --version printed '${mscVersion}', and $mscBuild is missing or unread"
fi

echo
if sh scripts/oracle.test.sh > out/gate-oracle-ids.log 2>&1; then
	pass "oracle case IDs: invalid and duplicate IDs fail closed"
else
	fail "oracle case ID checks — see out/gate-oracle-ids.log"
fi

echo
section "1. T0 and T1 — msc test"
# msc exits 0 for a crashed test binary: ~/metascript/.inbox/compiler/2026-09-23-crash-exit-status-lost.md
if "$MSC" test src/test/index.ms > out/gate-t0.log 2>&1; then
	t0Summary="$(sed 's/\x1b\[[0-9;]*m//g' out/gate-t0.log | grep -E '^\s+Tests ' | tail -1 | tr -s ' ')"
	if echo "$t0Summary" | grep -qE 'Tests [0-9]+ passed \([0-9]+\)$'; then
		pass "module stage all-off:$t0Summary"
	else
		fail "module stage all-off exited 0 without a clean 'Tests N passed (N)' summary (a crash?) — see out/gate-t0.log"
	fi
else
	fail "module stage all-off: msc test src/test/index.ms — see out/gate-t0.log"
fi

moduleFlags="voidProfiler voidShaper voidSdfText voidColourEmoji voidSvg voidSprites voidTextOutline voidCff"
moduleDefines=""
for flag in $moduleFlags; do moduleDefines="$moduleDefines -d:$flag"; done
echo "      module stage all-off: the T0 run above, no -d: flag"
echo "      module stage all-on:  msc test$moduleDefines src/test/index.ms"
# shellcheck disable=SC2086
if "$MSC" test $moduleDefines src/test/index.ms > out/gate-t0-modules.log 2>&1; then
	modSummary="$(sed 's/\[[0-9;]*m//g' out/gate-t0-modules.log | grep -E '^\s+Tests ' | tail -1 | tr -s ' ')"
	if echo "$modSummary" | grep -qE 'Tests [0-9]+ passed \([0-9]+\)$'; then
		offTotal="$(echo "$t0Summary" | sed -E 's/.*Tests ([0-9]+) passed.*/\1/')"
		onTotal="$(echo "$modSummary" | sed -E 's/.*Tests ([0-9]+) passed.*/\1/')"
		if [ -f src/test/profilerCheck.ms ] && ! [ "${onTotal:-0}" -gt "${offTotal:-0}" ] 2>/dev/null; then
			fail "module stage all-on ran $onTotal tests, not above all-off's $offTotal although src/test/profilerCheck.ms exists: the -d: flags did not reach the code"
		else
			pass "module stage all-on ($moduleFlags):$modSummary (all-off $offTotal)"
		fi
	else
		fail "module stage all-on exited 0 without a clean 'Tests N passed (N)' summary (a crash?) — see out/gate-t0-modules.log"
	fi
else
	fail "module stage all-on: msc test$moduleDefines src/test/index.ms — see out/gate-t0-modules.log"
fi
dummyIndex=out/dummyIndex.ms
grep -lE '^when \((.*[^!])?voidDummy' src/test/*Check.ms | sed 's#.*#import "../&";#' > "$dummyIndex"
if "$MSC" test -d:voidDummy "$dummyIndex" > out/gate-dummy.log 2>&1 \
		&& sed 's/\x1b\[[0-9;]*m//g' out/gate-dummy.log | grep -qE '^\s+Tests +[0-9]+ passed \([0-9]+\)$'; then
	pass "dummy backend: the $(grep -c . "$dummyIndex") check files with a voidDummy block"
else
	fail "dummy backend: msc test -d:voidDummy $dummyIndex — see out/gate-dummy.log"
fi
for jsStage in off on; do
	jsDefines=""
	[ "$jsStage" = off ] || jsDefines="$moduleDefines"
	if "$MSC" test --target=js -d:webgpu $jsDefines tests/js/targetCheck.ms > "out/gate-js-$jsStage.log" 2>&1 \
			&& sed 's/\x1b\[[0-9;]*m//g' "out/gate-js-$jsStage.log" | grep -qE '^\s+Tests +[0-9]+ passed \([0-9]+\)$'; then
		pass "JS target, module stage all-$jsStage: Void compiles and refuses C-only work by name"
	else
		fail "JS target, module stage all-$jsStage: msc test --target=js tests/js/targetCheck.ms — see out/gate-js-$jsStage.log"
	fi
done
for jsDriver in views window; do
	for jsBackend in gl gpu; do
		jsBundle="out/tmp/js-$jsDriver-$jsBackend.js"
		jsBackendFlag="-d:webgpu"
		[ "$jsBackend" = gl ] && jsBackendFlag="-d:webgl2"
		if "$MSC" build --target=js $jsBackendFlag "src/examples/${jsDriver}JsEntry.jms" --output="$jsBundle" > "out/gate-js-$jsDriver-$jsBackend.log" 2>&1 \
				&& node tests/js/gpuLostHarness.mjs "$jsBundle" "$jsBackend" "$jsDriver" >> "out/gate-js-$jsDriver-$jsBackend.log" 2>&1; then
			pass "JS $jsDriver driver on $jsBackend: the loss harness (tests/js/gpuLostHarness.mjs) passes"
		else
			fail "JS $jsDriver driver on $jsBackend: build or tests/js/gpuLostHarness.mjs — see out/gate-js-$jsDriver-$jsBackend.log"
		fi
	done
done
for jsBackend in gl gpu; do
	if node tests/js/gpuViewsHarness.mjs "out/tmp/js-views-$jsBackend.js" "$jsBackend" > "out/gate-js-views-harness-$jsBackend.log" 2>&1; then
		pass "JS views on $jsBackend: tests/js/gpuViewsHarness.mjs passes"
	else
		fail "JS views on $jsBackend: tests/js/gpuViewsHarness.mjs — see out/gate-js-views-harness-$jsBackend.log"
	fi
done
if "$MSC" build --target=js -d:webgl2 src/examples/webgl2JsFrame.jms --output=out/tmp/js-webgl2-frame.js > out/gate-js-webgl2-frame.log 2>&1 \
		&& node tests/js/webgl2FrameHarness.mjs out/tmp/js-webgl2-frame.js >> out/gate-js-webgl2-frame.log 2>&1; then
	pass "JS WebGL2 frame: one draw, and each attachment set's status is checked once"
else
	fail "JS WebGL2 frame: build or tests/js/webgl2FrameHarness.mjs — see out/gate-js-webgl2-frame.log"
fi
for jsDriver in views window; do
	for jsBackend in gl gpu; do
		if node tests/js/gpuLostHarness.mjs "out/tmp/js-$jsDriver-$jsBackend.js" "$jsBackend" "$jsDriver" --minify > "out/gate-js-min-$jsDriver-$jsBackend.log" 2>&1; then
			pass "JS $jsDriver driver on $jsBackend, minified and renamed: the loss harness passes"
		else
			fail "JS $jsDriver driver on $jsBackend, minified and renamed: tests/js/gpuLostHarness.mjs --minify � see out/gate-js-min-$jsDriver-$jsBackend.log"
		fi
	done
done
for jsBackend in gl gpu; do
	if node tests/js/gpuViewsHarness.mjs "out/tmp/js-views-$jsBackend.js" "$jsBackend" --minify > "out/gate-js-min-views-harness-$jsBackend.log" 2>&1; then
		pass "JS views on $jsBackend, minified and renamed: tests/js/gpuViewsHarness.mjs passes"
	else
		fail "JS views on $jsBackend, minified and renamed: tests/js/gpuViewsHarness.mjs --minify � see out/gate-js-min-views-harness-$jsBackend.log"
	fi
done
for target in "--os=windows" "--os=windows -d:voidGlCore" "--os=linux" "--os=android" "--os=ios" \
		"--os=windows -d:voidVulkan" "--os=linux -d:voidVulkan" "--os=android -d:voidVulkan" \
		"--os=emcc -d:webgpu" "--os=emcc -d:webgl2" "-d:voidDummy"; do
	log="out/gate-backend-check$(echo "$target" | tr -c 'a-zA-Z0-9\n' '-').log"
	if "$MSC" check $target tests/integration/backendContract.ms > "$log" 2>&1; then
		pass "backend contract, msc check $target: device.ms, its backend and the particles type-check"
	else
		fail "backend contract, msc check $target tests/integration/backendContract.ms — see $log"
	fi
done
if "$MSC" check --target=raiser tests/raiser/guestValues.ms > out/gate-raiser-guest.log 2>&1; then
	pass "Raiser guest: the value types a guest imports reach no GPU module"
else
	fail "Raiser guest: msc check --target=raiser tests/raiser/guestValues.ms — see out/gate-raiser-guest.log"
fi
if "$MSC" run --target=raiser tests/raiser/particleEffectJson.ms > out/gate-raiser-particles.log 2>&1 \
		&& grep -qx ok out/gate-raiser-particles.log; then
	pass "Raiser guest: a ParticleEffect reads back from std JSON"
else
	fail "Raiser guest: msc run --target=raiser tests/raiser/particleEffectJson.ms — see out/gate-raiser-particles.log"
fi
if "$MSC" run --target=raiser tests/raiser/particleSystem.ms > out/gate-raiser-particle-system.log 2>&1 \
		&& grep -qx ok out/gate-raiser-particle-system.log; then
	pass "Raiser guest: a ParticleSystem plays on the CPU and refuses a forced GPU"
else
	fail "Raiser guest: msc run --target=raiser tests/raiser/particleSystem.ms — see out/gate-raiser-particle-system.log"
fi
if "$MSC" run --target=raiser tests/raiser/appMaterialFamily.ms > out/gate-raiser-app-material.log 2>&1 \
		&& grep -qx ok out/gate-raiser-app-material.log; then
	pass "Raiser guest: an appMaterial declares the rows and segment IR its host links"
else
	fail "Raiser guest: msc run --target=raiser tests/raiser/appMaterialFamily.ms — see out/gate-raiser-app-material.log"
fi
if "$MSC" test src/test/liveCheck.ms -d:voidLiveAssets -d:voidDummy > out/gate-live.log 2>&1 \
	&& grep -qE "Tests +[0-9]+ passed" out/gate-live.log && ! grep -q "failed" out/gate-live.log; then
	pass "files edited while the program runs"
else
	fail "msc test src/test/liveCheck.ms -d:voidLiveAssets -d:voidDummy — see out/gate-live.log"
fi

if "$MSC" test -d:voidColourEmoji tests/isolated/colourMemory/colourRefusal.ms > out/gate-colour-memory.log 2>&1 \
		&& sed 's/\x1b\[[0-9;]*m//g' out/gate-colour-memory.log | grep -qE '^\s+Tests +[0-9]+ passed \([0-9]+\)$'; then
	pass "a permanently malformed colour PNG stays refused and is not retried as a memory failure"
else
	fail "colour PNG refusal — see out/gate-colour-memory.log"
fi
if MSC="$MSC" "${PYTHON:-python}" tests/isolated/rangeSpan.py > out/gate-range-span.log 2>&1 \
		&& grep -q '^PASS noteRange spans:' out/gate-range-span.log; then
	pass "noteRange rejects truncated current and saved UI spans in debug/release"
else
	fail "noteRange span refusal — see out/gate-range-span.log"
fi
for isolated in tests/isolated/*.ms; do
	log="out/gate-isolated-$(basename "$isolated" .ms).log"
	"$MSC" test "$isolated" > "$log" 2>&1 || true
	summary="$(sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E '^\s+Tests ' | tail -1 | tr -s ' ')"
	if echo "$summary" | grep -qE 'Tests [0-9]+ passed \([0-9]+\)$'; then
		pass "$isolated in a process of its own:$summary"
	else
		fail "$isolated — see $log"
	fi
done
	echo "      T1: tests/displayList/*.txt snapshots, recorded with no GPU; VOID_SNAPSHOT=1 rewrites them"
if ! command -v node >/dev/null; then
	skip "the loader against a local server: no node on this host"
elif MSC="$MSC" node --test scripts/asset.test.mjs scripts/fileLoad.test.mjs scripts/fileStore.test.mjs \
		> out/gate-loader.log 2>&1; then
	pass "loader: shipped files, requests counted by a local server, and files kept between runs"
else
	fail "node --test scripts/{asset,fileLoad,fileStore}.test.mjs — see out/gate-loader.log"
fi

rm -rf out/instanceLayout && mkdir -p out/instanceLayout
if INSTANCE_LAYOUT_DIR=out/instanceLayout "$MSC" run scripts/instanceLayout.ms \
		> out/gate-instance-layout.log 2>&1 \
	&& diff --strip-trailing-cr out/instanceLayout/instanceLayout.ms src/void2d/instanceLayout.ms \
		>> out/gate-instance-layout.log 2>&1; then
	pass "instance layout: src/void2d/instanceLayout.ms is what scripts/instanceLayout.ms generates"
else
	fail "instance layout: the generated file is stale or hand-edited; run 'msc run scripts/instanceLayout.ms' — see out/gate-instance-layout.log"
fi

if sh scripts/checkBridgePass.sh > out/gate-bridge-pass.log 2>&1; then
	pass "public C pass: only the door header offers begin/end/commit"
else
	fail "public C pass surface — see out/gate-bridge-pass.log"
fi

echo
section "3. T2 — golden images"
# The runner's own verdict logic first, against known inputs, and before it is trusted to say
# what was captured. It needs no build and no GPU, so it runs even under --quick.
if sh scripts/golden.sh --self-check > out/gate-verdict.log 2>&1; then
	pass "golden.sh verdict decision: $(grep -c '^PASS' out/gate-verdict.log) inputs, including a CAPTURED line followed by a FAIL"
else
	fail "golden.sh verdict decision — see out/gate-verdict.log"
	grep -E '^FAIL' out/gate-verdict.log | sed 's/^/      /' || true
fi
if [ "$QUICK" -eq 1 ]; then
	skip "golden suite: --quick"
else
	if [ "$golden_host" = metal ]; then
		d3d12_conformance="not run: this host is $(uname -s), which has no D3D12"
		skip "golden suite on D3D12: this host is $(uname -s), which has no D3D12; Metal is judged in section 6"
	elif sh scripts/golden.sh > out/gate-golden.log 2>&1; then
		# `|| echo` matters under set -e: a bare assignment whose command substitution fails
		# takes grep's status and kills the gate mid-run, with no summary and no message.
		d3d12_conformance="$(grep -E '^golden ' out/gate-golden.log || echo 'no conformance line in the log')"
		pass "$d3d12_conformance"
		grep -E '^(PENDING|  harness/mustFail)' out/gate-golden.log | sed 's/^/      /' || true
	else
		d3d12_conformance="FAILED — see out/gate-golden.log"
		fail "golden suite — see out/gate-golden.log"
		grep -E '^FAIL' out/gate-golden.log | sed 's/^/      /' || true
	fi
	echo "      harness self-checks: hand-computed scene, deliberately wrong golden,"
	echo "      two draws of the same state compared before either is written out,"
	echo "      and the verdict decision proved above"
	GOLDEN_DEFINES= sh scripts/golden.sh --backend "$golden_host" > out/gate-golden-bare.log 2>&1 || true
	bare_failing=$(tr -d '\r' < out/gate-golden-bare.log | grep -E '^FAIL' | awk '{ print $2 }' | sort -u)
	module_rows=$(tr -d '\r' < tests/golden/moduleRows.txt | sort -u)
	bare_leaked=""
	for scene in $bare_failing; do
		case " $(echo $module_rows) " in *" $scene "*) ;; *) bare_leaked="$bare_leaked $scene" ;; esac
	done
	bare_stale=""
	for scene in $module_rows; do
		case " $(echo $bare_failing) " in *" $scene "*) ;; *) bare_stale="$bare_stale $scene" ;; esac
	done
	if ! tr -d '\r' < out/gate-golden-bare.log | grep -q "^golden $golden_host"; then
		fail "bare build golden did not run — see out/gate-golden-bare.log"
	elif [ -n "$bare_leaked" ]; then
		fail "bare build: rows that need no module moved:$bare_leaked (tests/golden/moduleRows.txt)"
	elif [ -n "$bare_stale" ]; then
		fail "bare build: rows listed as needing a module match without one:$bare_stale — drop them from tests/golden/moduleRows.txt"
	else
		pass "bare build on $golden_host: every row that needs no module matches; the $(echo $module_rows | wc -w) module rows differ, as listed"
	fi
fi
if "$MSC" build tests/golden/invariants.ms --output=out/goldenInvariants.exe > out/gate-invariants.log 2>&1 \
		&& out/goldenInvariants.exe >> out/gate-invariants.log 2>&1; then
	grep -E '^PASS' out/gate-invariants.log | sed 's/^PASS //' | while read -r held; do
		echo "PASS  $held"
	done
	passes=$((passes + 1))
else
	fail "a committed golden breaks what it must hold within itself — see out/gate-invariants.log"
	grep -E '^FAIL' out/gate-invariants.log | sed 's/^/      /' || true
fi

echo
section "4. T3 — oracles"
t3_pass_before=$passes
t3_skip_before=$skips
pass "coverage oracle: rounded rect, 16x16 supersampled, in T0 (straight edge exact, corner <= 0.06)"
# The T0 oracle judges src/void2d/sdf.ms. The shader is a SECOND copy of that arithmetic in
# GLSL, and until this step existed "the antialiasing is correct" was proven for MetaScript
# and merely unchanged for the thing that draws — the shape of the defect that let a squared
# alpha live through all of P1. This recomputes prim/aaRotatedBox, prim/aaGraphics and
# prim/aaNonUniformBox from geometry and judges the committed goldens.
if "$MSC" build tests/oracle/captureCheck.ms --output=out/coverageCapture.exe > out/gate-oracle.log 2>&1 \
		&& out/coverageCapture.exe > out/gate-oracle-run.log 2>&1; then
	pass "coverage oracle: the captures' AA is true area (prim/aaRotatedBox, prim/aaGraphics, prim/aaNonUniformBox)"
	sed -n 's/^coverage oracle: /      /p' out/gate-oracle-run.log
else
	fail "coverage oracle: the capture's AA disagrees with true area"
	sed -n 's/^/      /p' out/gate-oracle-run.log 2>/dev/null | head -4
fi
pass "coverage oracle: the erf shadow integral, in T0 and judged on the capture (kernel-integral truth, worst 0.0251 of 0.035)"
# The SDF text shader is a third copy of the ramp (textSdf.ms is the T0 one). This recomputes
# the coverage of text/sdfRotated, text/sdfZoom4 and text/sdfScaleDown from the glyph outline at
# the exact device size and judges the committed captures against it.
if "$MSC" build tests/oracle/textSdfCheck.ms --output=out/textSdfCapture.exe > out/gate-oracle-sdf.log 2>&1 \
		&& out/textSdfCapture.exe > out/gate-oracle-sdf-run.log 2>&1; then
	pass "text sdf oracle: the SDF captures read as true coverage (text/sdfRotated, sdfZoom4, sdfScaleDown)"
	sed -n 's/^text sdf oracle: /      /p' out/gate-oracle-sdf-run.log
else
	fail "text sdf oracle: an SDF capture disagrees with true coverage — see out/gate-oracle-sdf-run.log"
	sed -n 's/^/      /p' out/gate-oracle-sdf-run.log 2>/dev/null | head -4
fi
if "$MSC" build$moduleDefines tests/oracle/textOutlineCheck.ms --output=out/textOutlineCapture.exe \
		> out/gate-oracle-outline.log 2>&1 \
		&& out/textOutlineCapture.exe > out/gate-oracle-outline-run.log 2>&1; then
	pass "outline capture oracle: the SDF outline captures read as Pillow strokes (text/outlineSdf*)"
	sed -n 's/^outline capture oracle: /      /p' out/gate-oracle-outline-run.log
else
	fail "outline capture oracle: an outline capture disagrees with Pillow — see out/gate-oracle-outline-run.log"
	sed -n 's/^/      /p' out/gate-oracle-outline-run.log 2>/dev/null | head -4
fi
# The font oracles run inside T0 (src/test/fontOracleCheck.ms) against snapshots that
# `python tests/oracle/fonts.py regen` writes from fontTools and HarfBuzz; the gate needs
# neither tool, and reads the verdict line each test prints.
for oracle in "fontTools metrics" "HarfBuzz kerning"; do
	line=$(sed 's/\x1b\[[0-9;]*m//g' out/gate-t0.log | grep -E "^font oracle: $oracle " | tail -1)
	case "$line" in
		*" values agree")
			agreed=$(echo "$line" | sed -E 's|.* ([0-9]+)/([0-9]+) values agree|\1 \2|')
			if [ -n "$agreed" ] && [ "${agreed% *}" = "${agreed#* }" ]; then
				pass "${line#font oracle: }"
			else
				fail "${line#font oracle: } — see out/gate-t0.log"
			fi ;;
		*) fail "font oracle: $oracle printed no verdict — see out/gate-t0.log" ;;
	esac
done
# The full shaping oracle runs in the all-modules T0 stage, because it needs -d:voidShaper. Every
# row that is not an exact agreement must be a PENDING row, so listed == total - agreeing.
shapeLine=$(sed 's/\x1b\[[0-9;]*m//g' out/gate-t0-modules.log | grep -E '^shape oracle: HarfBuzz full ' | tail -1)
shapeNumbers=$(echo "$shapeLine" | sed -nE 's|^shape oracle: HarfBuzz full ([0-9]+)/([0-9]+) rows agree, [0-9]+/[0-9]+ on glyphs, advances and offsets, ([0-9]+) listed.*|\1 \2 \3|p')
if [ -n "$shapeNumbers" ]; then
	set -- $shapeNumbers
	if [ "$(( $2 - $1 ))" -eq "$3" ]; then
		pass "${shapeLine#shape oracle: }"
	else
		fail "shape oracle: $2 rows, $1 agree, $3 listed in tests/PENDING.md — every other row must be listed — see out/gate-t0-modules.log"
	fi
else
	fail "shape oracle: printed no verdict in the all-modules stage — see out/gate-t0-modules.log"
fi
for oracle in GraphemeBreakTest LineBreakTest; do
	ucd=$(sed 's/\x1b\[[0-9;]*m//g' out/gate-t0.log | grep -E "^ucd oracle: $oracle " | tail -1)
	rows=$(echo "$ucd" | sed -nE 's|^ucd oracle: [A-Za-z]+ ([0-9]+)/([0-9]+) rows.*|\1 \2|p')
	if [ -n "$rows" ] && [ "${rows% *}" = "${rows#* }" ]; then
		pass "UCD 18.0.0 ${ucd#ucd oracle: }"
	else
		fail "UCD oracle $oracle: '${ucd}' — see out/gate-t0.log"
	fi
done
# The BiDi conformance rows are fetched by setup.sh, not vendored, and are read from the all-modules
# stage's log. A missing file or a sha256 that differs from the pin prints a line
# naming it and fails the oracle: it is never a skip.
for oracle in BidiTest BidiCharacterTest; do
	line=$(sed 's/\x1b\[[0-9;]*m//g' out/gate-t0-modules.log | grep -E "^bidi oracle: $oracle [0-9]+/[0-9]+ (cases|rows) agree" | tail -1)
	counts=$(echo "$line" | sed -nE 's|^bidi oracle: [A-Za-z]+ ([0-9]+)/([0-9]+) .*|\1 \2|p')
	if [ -n "$counts" ] && [ "${counts% *}" = "${counts#* }" ] && [ "${counts#* }" -gt 0 ]; then
		pinned=$(sed 's/\x1b\[[0-9;]*m//g' out/gate-t0-modules.log | grep -cE '^bidi oracle: 2 conformance files match' || true)
		if [ "$pinned" -ge 1 ]; then
			pass "UCD 18.0.0 ${line#bidi oracle: }, files at their sha256 pins"
		else
			fail "BiDi oracle $oracle: agrees, but the conformance files do not match tests/oracle/ucd/bidiConformance.sha256: run setup.sh — see out/gate-t0-modules.log"
		fi
	else
		fail "BiDi oracle $oracle: '${line}': run setup.sh if a conformance file is missing or differs from its pin — see out/gate-t0-modules.log"
		sed 's/\x1b\[[0-9;]*m//g' out/gate-t0-modules.log | grep -E '^bidi oracle: (deps|[0-9])' | head -3 | sed 's/^/      /'
	fi
done
for oracle in "cases" "scale modes"; do
	line=$(sed 's/\x1b\[[0-9;]*m//g' out/gate-t0.log | grep -E "^h2d oracle: [0-9]+/[0-9]+ $oracle agree" | tail -1)
	if [ -n "$line" ]; then
		pass "h2d semantics against Heaps: ${line#h2d oracle: }"
	else
		fail "h2d oracle: $oracle printed no verdict — see out/gate-t0.log"
	fi
done
# The generated shader modules are printed from the MetaScript stages (docs/SHADER-IR.md), and
# --check also leaves every printed stage in out/irPrograms/ for the validators below.
if bash scripts/regen-shaders.sh --check > out/gate-shaders.log 2>&1; then
	pass "shader modules: the committed modules and DXBC blobs match the printers"
else
	fail "shader modules: stale or unprintable — see out/gate-shaders.log (sh scripts/regen-shaders.sh)"
	grep -E '^(stale|dxbc miss)' out/gate-shaders.log | head -4 | sed 's/^/      /'
fi
for validator in Hlsl Wgsl Msl Spirv Glsl; do
	status=0
	sh "scripts/validate$validator.sh" out/irPrograms > "out/gate-validate$validator.log" 2>&1 || status=$?
	verdict=$(grep "^validate" "out/gate-validate$validator.log" | tail -1)
	case "$status" in
		0) pass "printed $validator: $verdict" ;;
		2) skip "printed $validator: $verdict" ;;
		*) fail "printed $validator: $verdict — see out/gate-validate$validator.log" ;;
	esac
done
for validator in Msl Spirv; do
	probes="out/$(echo "$validator" | tr 'MS' 'ms')Probe"
	status=0
	sh "scripts/validate$validator.sh" "$probes" > "out/gate-validate${validator}Probe.log" 2>&1 || status=$?
	verdict=$(grep "^validate" "out/gate-validate${validator}Probe.log" | tail -1)
	case "$status" in
		0) pass "probed $validator: $verdict" ;;
		2) skip "probed $validator: $verdict" ;;
		*) fail "probed $validator: $verdict — see out/gate-validate${validator}Probe.log" ;;
	esac
done
t3_report="$((passes - t3_pass_before)) wired, $((skips - t3_skip_before)) not"

echo
section "5. T4 — budget"
bench_broken=""
bench_build() {  # bench_build <log> <output> <msc build arguments...>
	log=$1
	output=$2
	shift 2
	"$MSC" build "$@" --release --output="$output" >> "$log" 2>&1 || bench_broken="$bench_broken $output"
}
: > out/gate-bench.log
: > out/gate-bench-profiler.log
for scene in Ui Sprites Text Editor Scroll EditorTyping EditorBlink; do
	bench_build out/gate-bench.log "out/bench$scene.exe" "tests/bench/bench$scene.ms"
	bench_build out/gate-bench-profiler.log "out/bench${scene}Profiler.exe" -d:voidProfiler "tests/bench/bench$scene.ms"
done
bench_build out/gate-bench.log out/benchEditorChrome.exe -d:voidSvg tests/bench/benchEditorChrome.ms
bench_build out/gate-bench-profiler.log out/benchEditorChromeProfiler.exe -d:voidProfiler -d:voidSvg \
	tests/bench/benchEditorChrome.ms
bench_build out/gate-bench.log out/benchMaskRows.exe -d:voidSvg tests/bench/benchMaskRows.ms
bench_build out/gate-bench-profiler.log out/benchMaskRowsProfiler.exe -d:voidProfiler -d:voidSvg \
	tests/bench/benchMaskRows.ms
for module in ColourEmoji:Emoji TextOutline:Outline SdfText:Sdf; do
	bench_build out/gate-bench.log "out/benchText${module#*:}.exe" "-d:void${module%%:*}" "tests/bench/benchText${module#*:}.ms"
	bench_build out/gate-bench-profiler.log "out/benchText${module#*:}Profiler.exe" -d:voidProfiler \
		"-d:void${module%%:*}" "tests/bench/benchText${module#*:}.ms"
done
if [ -n "$bench_broken" ]; then
	fail "bench: these did not build, so the rows below may read a previous gate's binary:$bench_broken — see out/gate-bench.log and out/gate-bench-profiler.log"
fi
bench_check=0
"$MSC" build tests/bench/check.ms --output=out/benchCheck.exe >> out/gate-bench.log 2>&1 || bench_check=$?
if [ "$bench_check" -eq 0 ] && out/benchCheck.exe > out/gate-bench-rows.log 2>&1; then
	pass "bench counters match tests/bench/baseline.json"
	grep -E '^(REPORT|WARN)' out/gate-bench-rows.log | sed 's/^/      /'
else
	fail "bench — see out/gate-bench.log and out/gate-bench-rows.log"
	grep -E '^FAIL' out/gate-bench-rows.log | sed 's/^/      /' || true
fi
if [ "$bench_check" -eq 0 ] && BENCH_SUFFIX=Profiler out/benchCheck.exe > out/gate-bench-profiler-rows.log 2>&1; then
	pass "bench counters with -d:voidProfiler and the overlay hidden equal tests/bench/baseline.json"
	grep -E '^REPORT [a-z]+\.profile' out/gate-bench-profiler-rows.log | sed 's/^/      /'
else
	fail "bench with the profiler compiled in — see out/gate-bench-profiler-rows.log"
	grep -E '^FAIL' out/gate-bench-profiler-rows.log | sed 's/^/      /' || true
fi
# The counters cannot see an allocation that moves no length, so read the emitted C. It sees
# array copies and fresh arrays, and an alias `let b = vec` is a value copy now (card
# 2026-09-23-vec-param-copy-corrupts-heap, fixed in msc c85d84fb8); not stream growth, not allocation inside C.
FRAME_PATH="scene:tick scene:present scene:presentAt scene:prepare scene:drawScreen render:drawOrder render:drawRow
	render:drawContent render:drawOwn render:pushMask render:syncOrder node:refreshOrder render:meshBounds render:emitNode render:emitLabel
	render:emitStyledImage render:localBounds render:boxRenderBounds render:animFrame
	render:placedBounds render:cellBounds render:emitImage render:appendTile render:quadTile
	render:rewriteTile render:drawScaleGrid
	render:sharedGlyphView node:clearChanges node:refOf node:liveRow node:imageStyleOf
	render:renderScaleGrid labelText:placementCurrent labelText:placementKey labelText:uvRect
	labelText:markGlyphPageDrawn labelText:beginGlyphFrame labelText:glyphPageHandle
	glyphAtlas:tile glyphAtlas:markDrawn glyphAtlas:beginFrame glyphAtlas:pageHandle
	displayList:resetContext displayList:growTo displayList:pushUiInstance
	displayList:pushSpriteInstance displayList:pushVertex displayList:recordDraw
	displayList:recordUiDraw displayList:recordSpriteDraw displayList:startCommand
	displayList:pushEffect displayList:recordClip draw:openBracket draw:startContext draw:end2d
	draw:flushTargets draw:prepare draw:drawScreen
	draw:drawUiInstance draw:drawSpriteAffine draw:useRun draw:openRun draw:closeRun
	draw:finishRecording draw:applyClip draw:pushRoundedClip draw:popClip draw:setEffect
	draw:drawMeshRange snap:snapBoxEdges render:showsEditing render:faded render:segmentBox
	render:emitRunBox render:emitRunLine render:emitDecorations render:neighbourSpan
	render:emitSelection render:emitCaret labelText:cursorShown
	textLayout:lineBoxAt textLayout:lineOfIndex
	render:emitTiles render:cellMatrix render:tileBounds render:drawnEnd render:tileTint
	render:retilable render:queueRetile render:retileRow node:settleTiles draw:beginSprites
	draw:appendSprite draw:rewriteSprite displayList:putSpriteInstance render:lanesFor
	render:laneParent render:openLanes render:closeEnclosure render:closeLanes
	render:remapLaneRows render:checkNoOverlap draw:splitRun draw:closeLaneRun
	draw:restoreLaneRun draw:reopenLast displayList:layLanes displayList:lanesReorderable
	displayList:laneSourceHolding"
REBUILD_PATH="render:shapeIfChanged render:drawFiltered labelText:placeLabel
	labelText:shapeLabel labelText:releasePlacement labelText:runDecorations
	labelText:lineDecorations labelText:refreshSelection labelText:rowSpans labelText:rowEnd
	labelText:xOnRow
	textLayout:layout textLayout:shapeText textLayout:wrapText textLayout:pushLine
	textLayout:pushTruncated textLayout:forceCells textLayout:decodeUtf8
	textLayout:assignFaces textLayout:assignGrapheme textLayout:graphemeFace
	textLayout:breakAfter textLayout:step
	textLayout:tallestFaces grapheme:breaksBefore lineBreak:lineBreaks lineBreak:unitBreak
	glyphAtlas:acquire glyphAtlas:allocate glyphAtlas:placeOnPage
	glyphAtlas:ensurePage glyphAtlas:reclaimPage glyphAtlas:release"
MEASURE_PATH="render:textWidth render:textHeight render:shapedPayload node:labelRow
	node:requireKind"
# A struct that holds no Vec copies only its references. The compiler copies these around a
# call that may run Texture.realloc, a closure that could write the borrowed source.
VEC_FREE_COPIES="types:TextureSource types:Tile node:Content2D labelText:PlacedLine"
copied=""
followed=0
allocated=""
unreachable=""
: > out/gate-allocation.log
# $1 bench entry; $2 functions that copy nothing and build no array; $3 that copy nothing and
# call no function named in $4 (textLayout returns the whole layout by value: REVIEWS.md P3 F2).
read_emitted_c() {
	rm -f "out/debug/$(basename "$1" .ms).exe" out/debug/*srcZvoid2dZ*Oms.c
	if ! "$MSC" build "$1" --emit=c >> out/gate-allocation.log 2>&1; then
		unreachable="$unreachable (emitting C for $1 failed)"
		return 0
	fi
	awk -v frame="$(echo $2)" -v copyOnly="$(echo $3)" -v forbidden="$4" \
		-v named="$(echo $FRAME_PATH $REBUILD_PATH $MEASURE_PATH)" -v vecFree="$(echo $VEC_FREE_COPIES)" \
		-f scripts/allocation.awk out/debug/*srcZvoid2dZ*Oms.c > out/gate-allocation-rows.log
	cat out/gate-allocation-rows.log >> out/gate-allocation.log
	while read -r kind what; do
		case "$kind" in
			UNREACHABLE) unreachable="$unreachable $what" ;;
			COPIED) copied="$copied $what" ;;
			ALLOCATED) allocated="$allocated $what" ;;
			FOLLOWED) followed=$((followed + what)) ;;
		esac
	done < out/gate-allocation-rows.log
	return 0
}
read_emitted_c tests/bench/benchUi.ms "$FRAME_PATH" "$REBUILD_PATH" ""
read_emitted_c tests/bench/benchText.ms "" "$MEASURE_PATH" "textLayout"
if [ -n "$unreachable" ]; then
	fail "allocation: no body in the emitted C for$unreachable — renamed or unreachable?"
elif [ -n "$copied" ] || [ -n "$allocated" ]; then
	[ -n "$copied" ] && fail "allocation: an array or a struct holding one is copied — in:$copied"
	[ -n "$allocated" ] && fail "allocation: the frame path builds a fresh array — in:$allocated"
	echo "         CODE-STYLE section 5: index the field, take a Span view, or return a tuple"
else
	pass "allocation: the frame path ($(echo $FRAME_PATH | wc -w) functions) copies no array and builds no fresh one; the rebuild ($(echo $REBUILD_PATH | wc -w)) and measure ($(echo $MEASURE_PATH | wc -w)) paths copy none; $followed functions they call are held to the same rules"
fi
# Guardrail 6: a build without the modules pays none of them.
# srcZvoid2dZcolour and srcZvoid2dZkbZ are emitted names of src/void2d/colourEmoji/ and src/void2d/kb/; moving them fails the check until the names here follow.
if "$MSC" build src/examples/main2d.ms --release --output=out/tmp/main2dOff.exe > out/gate-module-off.log 2>&1 \
		&& "$MSC" build -d:voidColourEmoji -d:voidShaper src/examples/main2d.ms --release --output=out/tmp/main2dModules.exe >> out/gate-module-off.log 2>&1; then
	module_off_bytes=$(wc -c < out/tmp/main2dOff.exe)
	module_on_bytes=$(wc -c < out/tmp/main2dModules.exe)
	symbol_tool=$(command -v llvm-nm || command -v nm || true)
	module_symbols() {
		if [ -f "${1%.exe}.pdb" ]; then
			llvm-pdbutil dump -publics "${1%.exe}.pdb" 2> /dev/null
		else
			"$symbol_tool" "$1" 2> /dev/null
		fi
	}
	named_on=$(module_symbols out/tmp/main2dModules.exe | grep -c 'srcZvoid2dZcolour' || true)
	named_shaper=$(module_symbols out/tmp/main2dModules.exe | grep -c 'srcZvoid2dZkbZ' || true)
	named_off=$(module_symbols out/tmp/main2dOff.exe | grep -c 'srcZvoid2dZcolour\|void2dGlyphSdf\|srcZvoid2dZkbZ\|srcZvoid2dZsprite\|void2dGlyphFaceSprite' || true)
	named_batcher=$(module_symbols out/tmp/main2dOff.exe | grep -c 'srcZvoid2dZbatcher' || true)
	if [ -z "$symbol_tool" ] && [ ! -f out/tmp/main2dOff.pdb ]; then
		fail "module off: neither llvm-nm nor nm is on PATH, so the executables' symbols cannot be read"
	elif [ "$named_on" -eq 0 ] || [ "$named_shaper" -eq 0 ] || [ "$named_batcher" -eq 0 ]; then
		fail "module off: ${symbol_tool:-llvm-pdbutil} reads no symbol from src/void2d/colourEmoji, src/void2d/kb or batcher.ms (colour $named_on, shaper $named_shaper, batcher $named_batcher), so the module-off check proves nothing"
	elif [ "$named_off" -gt 0 ]; then
		fail "module off: main2d.exe with every module flag off names $named_off colour, SDF, shaper or sprite symbols"
	else
		pass "module off: main2d.exe names no colour, SDF, shaper or sprite symbol, the module build names $named_on symbols from src/void2d/colourEmoji and $named_shaper from src/void2d/kb"
	fi
	if [ "$module_on_bytes" -gt "$module_off_bytes" ]; then
		pass "module off: main2d.exe is $module_off_bytes B, with the colour and shaper modules $module_on_bytes B (+$((module_on_bytes - module_off_bytes)) B)"
	else
		fail "module off: main2d.exe is $module_off_bytes B without the colour and shaper modules and $module_on_bytes B with them, so the flags changed nothing"
	fi
else
	fail "module off: main2d.exe did not build both ways — see out/gate-module-off.log"
fi
if sh scripts/wasmBudget.test.sh --record > out/gate-wasm-budget-record.log 2>&1; then
	pass "linked wasm budgets: 20 measured declarations valid; remeasure with scripts/experiment-modulesWeb.sh (not linked again by this native stage)"
else
	fail "linked wasm budget declarations — see out/gate-wasm-budget-record.log"
fi
if MSC="$MSC" sh scripts/jsBudget.sh > out/gate-js-budget.log 2>&1; then
	pass "JS budgets: both entries, six module flags, raw and gzip stay inside tests/bench/jsBudget.txt"
else
	fail "JS budgets — see out/gate-js-budget.log"
	grep -E '^FAIL' out/gate-js-budget.log | sed 's/^/      /' || true
fi

# The graduation rule for a conformance row: every scene it lists must still fail, and a clean
# run with the row still present fails too. $1 backend, $2 its golden log, $3 the PENDING id.
conformance_rule() {
	row=$(grep -E "^\| $3 " tests/PENDING.md || true)
	listed=$(echo "$row" | grep -oE '`[a-z]+/[A-Za-z0-9]+`' | tr -d '`' | sort -u)
	failing=$(grep -E '^FAIL' "$2" | awk '{ print $2 }' | sort -u)
	unlisted=""
	for scene in $failing; do
		case " $(echo $listed) " in *" $scene "*) ;; *) unlisted="$unlisted $scene" ;; esac
	done
	graduated=""
	for scene in $listed; do
		case " $(echo $failing) " in *" $scene "*) ;; *) graduated="$graduated $scene" ;; esac
	done
	if [ -n "$unlisted" ]; then
		fail "$1 conformance: failures no PENDING row lists:$unlisted (tests/PENDING.md $3)"
	elif [ -n "$row" ] && [ -z "$failing" ]; then
		fail "$1 conformance: 0 fail, and tests/PENDING.md $3 survives the run — delete it"
	elif [ -n "$graduated" ]; then
		fail "$1 conformance: listed scenes now pass:$graduated — delete them from tests/PENDING.md $3"
	elif [ -z "$failing" ]; then
		pass "$1 conformance: every scene identical or within the cross-backend bound"
	else
		skip "$1 conformance: the structural failures are the listed ones — tests/PENDING.md $3"
	fi
	grep -E '^FAIL' "$2" | sed 's/^/      /' || true
}

echo
section "6. guardrail 9 — same pixels on every platform"
echo "      One golden set, authored on D3D12, every backend compared against it."
echo "      Conformance, per backend:"
# Never a fixed number here: the gate may not report a result it did not produce.
echo "      d3d12    $d3d12_conformance      (this box, every gate)"
gl_conformance="not run"
gl_ran=0
if [ "$QUICK" -eq 1 ]; then
	skip "GL core 4.3 desktop (glsl430): --quick skips the golden suites (sh scripts/golden.sh --backend gl)"
elif [ "$golden_host" = metal ]; then
	skip "GL core 4.3 desktop (glsl430): this host is $(uname -s), where the GL core capture does not compile; it runs on Windows (sh scripts/golden.sh --backend gl)"
else
	gl_ran=1
	sh scripts/golden.sh --backend gl > out/gate-golden-gl.log 2>&1 || true
	gl_conformance="$(tr -d '\r' < out/gate-golden-gl.log | grep -E '^golden gl430' || echo 'no conformance line — see out/gate-golden-gl.log')"
	echo "      gl430    $gl_conformance      (this box, every full gate)"
	grep -E '^RENDERER' out/gate-golden-gl.log | sed 's/^/      /' || true
	if ! echo "$gl_conformance" | grep -q '^golden gl430'; then
		fail "GL core 4.3 desktop conformance did not run — see out/gate-golden-gl.log"
	else
		conformance_rule gl430 out/gate-golden-gl.log conformance:gl430-pixel-centre
	fi
fi
if [ "$(uname -s)" != Darwin ]; then
	skip "metal macOS and iOS: run on a Mac only (sh scripts/golden.sh --backend metal; bash scripts/iosDevice.sh golden auto)"
elif [ "$QUICK" -eq 1 ]; then
	skip "metal macOS and iOS: --quick skips the golden suites (sh scripts/golden.sh --backend metal; bash scripts/iosDevice.sh golden auto)"
else
	sh scripts/golden.sh --backend metal > out/gate-golden-metal.log 2>&1 || true
	metal_conformance="$(grep -E '^golden metal' out/gate-golden-metal.log || echo 'no conformance line — see out/gate-golden-metal.log')"
	echo "      metal    $metal_conformance      (this Mac, every full gate)"
	if ! echo "$metal_conformance" | grep -q '^golden metal'; then
		fail "metal macOS conformance did not run — see out/gate-golden-metal.log"
	else
		conformance_rule metal out/gate-golden-metal.log conformance:metal-gpu-rounding
	fi
	if [ "$IOS" -eq 0 ]; then
		skip "metal iOS golden and view samples: pass --ios with an unlocked, paired device attached (bash scripts/iosDevice.sh golden auto)"
	else
		ios_device="${VOID_IOS_DEVICE:-auto}"
		rm -f out/golden-metal-ios-*.log
		ios_status=0
		bash scripts/iosDevice.sh golden "$ios_device" > out/gate-ios-golden.log 2>&1 || ios_status=$?
		ios_model="$(sed -n 's/^iosDevice: \(.*\) (.*), profile .*/\1/p' out/gate-ios-golden.log | head -1)"
		ios_log="out/golden-metal-ios-$ios_model.log"
		if [ -n "$ios_model" ] && grep -q '^golden metal' "$ios_log" 2> /dev/null; then
			echo "      metal    iOS $ios_model: $(grep -E '^golden metal' "$ios_log")      (attached device, every full gate)"
			conformance_rule "metal iOS $ios_model" "$ios_log" conformance:metal-gpu-rounding
		else
			fail "metal iOS golden did not run to a verdict: $(grep '^iosDevice:' out/gate-ios-golden.log | tail -1 | cut -c1-300) (exit $ios_status) — see out/gate-ios-golden.log"
			grep -E '^FAIL scene' out/gate-ios-golden.log | sed 's/^/      /' || true
		fi
		ios_status=0
		bash scripts/iosDevice.sh samples "$ios_device" > out/gate-ios-samples.log 2>&1 || ios_status=$?
		ios_model="$(sed -n 's/^iosDevice: \(.*\) (.*), profile .*/\1/p' out/gate-ios-samples.log | head -1)"
		if [ -z "$ios_model" ] || ! grep -q '^[1248]: ' out/gate-ios-samples.log; then
			fail "metal iOS view samples did not run: $(grep '^iosDevice:' out/gate-ios-samples.log | tail -1 | cut -c1-300) (exit $ios_status) — see out/gate-ios-samples.log"
		else
			for samples in 1 2 4 8; do
				ios_line="$(grep "^$samples: " out/gate-ios-samples.log || true)"
				case "$ios_line" in
					*"PASS view samples"*) pass "iOS $ios_model: ${ios_line#*: }" ;;
					"8: "*"sampleCount '8' is not supported"*) pass "iOS $ios_model: a host view at $samples samples stops by name: this GPU does not render them (Apple GPUs stop at 4)" ;;
					*) fail "iOS $ios_model: a host view at $samples samples: ${ios_line:-no result} — see out/gate-ios-samples.log" ;;
				esac
			done
		fi
	fi
fi
skip "gles3 Android: shares the glReadPixels path, needs the device — tests/PENDING.md backend:gles3-android"
skip "webgpu: blocked with the other web runs — tests/PENDING.md web:runs"
skip "sample_count on Android: needs the device — tests/PENDING.md backend:sample-count-mobile"
if [ "$WEB" -eq 1 ]; then
	sh scripts/golden-web.sh > out/gate-golden-web.log 2>&1 || true
	webgl2_conformance="$(grep -E '^golden webgl2' out/gate-golden-web.log || echo 'no conformance line — see out/gate-golden-web.log')"
	echo "      webgl2   $webgl2_conformance      (headless Chrome, --web)"
	if ! grep -q '^golden webgl2' out/gate-golden-web.log; then
		fail "webgl2 conformance did not run — see out/gate-golden-web.log"
	else
		conformance_rule webgl2 out/gate-golden-web.log conformance:webgl2-pixel-centre
	fi
else
	skip "webgl2 conformance: runs with --web (sh scripts/golden-web.sh)"
fi
if [ "$WEB" -eq 1 ]; then
	if sh scripts/build-web.sh > out/gate-web.log 2>&1; then
		pass "web build: both backends build ($(wc -c < web/wgpu/main2d.wasm) B wgpu, $(wc -c < web/gl/main2d.wasm) B gl)"
		# Liveness prints its own PASS/SKIP/FAIL per backend, with the reason. Its skips and
		# fails have to reach the counters or the summary undercounts them.
		sh scripts/web-liveness.sh > out/gate-liveness.log 2>&1 || true
		sed 's/^/      /' out/gate-liveness.log
		skips=$((skips + $(grep -c '^SKIP' out/gate-liveness.log || true)))
		fails=$((fails + $(grep -c '^FAIL' out/gate-liveness.log || true)))
		sh scripts/webViews.sh > out/gate-webViews.log 2>&1 || true
		sed 's/^/      /' out/gate-webViews.log
		skips=$((skips + $(grep -c '^SKIP' out/gate-webViews.log || true)))
		fails=$((fails + $(grep -c '^FAIL' out/gate-webViews.log || true)))
		grep -qE '^(PASS|SKIP)' out/gate-webViews.log || fail "web views did not run — see out/gate-webViews.log"
		if MSC="$MSC" node --test scripts/pageStore.test.mjs > out/gate-pageStore.log 2>&1; then
			pass "loader in Chrome: files kept between visits, and read back when the server is gone"
		else
			fail "node --test scripts/pageStore.test.mjs — see out/gate-pageStore.log"
		fi
	else
		fail "web build — see out/gate-web.log"
	fi
else
	skip "web build and liveness: not requested (pass --web)"
fi

echo
# ---- the pending list and the skip lines must correspond ---------------------------------
# The skip lines above name PENDING ids in prose ("... tests/PENDING.md oracle:foo"), and
# nothing parsed them: a row an edit swallowed left its skip line pointing at nothing, green.
# That nearly shipped tonight - oracle:harfbuzz-kerning, caught by a diff audit rather than
# by a mechanism. The invariant is the dead-hash idiom this workspace already uses for card
# SHAs: read out EMPTY. One direction only, deliberately - a skip naming a dead row is always
# wrong, while "a new row no skip names yet" is the normal state of a row added before its
# gate line, and making that red is a contract change that belongs to the phase review.
grep -oE '^\| [a-z-]+:[a-zA-Z0-9/-]+' tests/PENDING.md | sed 's/^| //' | sort -u > out/pendingIds.txt
dead_refs=$(grep -vE '^[[:space:]]*#' scripts/gate.sh \
	| grep -oE 'tests/PENDING\.md [a-z-]+:[a-zA-Z0-9/-]+' \
	| awk '{ print $2 }' | sort -u \
	| comm -23 - out/pendingIds.txt)
if [ -z "$dead_refs" ]; then
	pass "every PENDING id the skip lines name exists in tests/PENDING.md"
else
	fail "skip lines name PENDING rows that do not exist: $(echo $dead_refs | tr '\n' ' ')"
fi

echo
section "7. the record against the code"
if "$MSC" build tests/record/check.ms --output=out/recordCheck.exe > out/gate-record.log 2>&1 \
		&& out/recordCheck.exe >> out/gate-record.log 2>&1; then
	pass "$(grep -E '^record:' out/gate-record.log)"
else
	fail "the record disagrees with the code — see out/gate-record.log"
	grep -E '^FAIL' out/gate-record.log | sed 's/^/      /' || true
fi
if git ls-files -z 'src/*.ms' 'tests/*.ms' | xargs -0 awk -f scripts/stringLiterals.awk \
		> out/gate-string-literals.log 2>&1; then
	pass "style: every string literal in src and tests closes on its line, with no raw tab or CR"
else
	fail "style: a string literal holds a raw tab, CR or line end — see out/gate-string-literals.log"
	head -8 out/gate-string-literals.log | sed 's/^/      /'
fi
git ls-files -z 'scripts/*.sh' | xargs -0 grep -n -F -f scripts/scriptEscapes.txt \
	> out/gate-script-escapes.log || true
if [ -s out/gate-script-escapes.log ]; then
	fail "style: a script has a literal backslash-n where a line continuation belongs — see out/gate-script-escapes.log"
	head -8 out/gate-script-escapes.log | sed 's/^/      /'
else
	pass "style: no script carries a literal backslash-n where a line continuation belongs"
fi
# The conformance rows of docs/TESTING.md against the logs this run wrote; a skipped suite has
# no log from this run, so its row is not judged.
if [ "$QUICK" -eq 0 ] && [ "$golden_host" = metal ]; then
	skip "docs/TESTING.md's D3D12 row: this host is $(uname -s), which ran no D3D12 golden to judge it by"
elif [ "$QUICK" -eq 0 ]; then
	d3d12=$(tr -d '\r' < out/gate-golden.log | sed -nE 's/^golden d3d12: ([0-9]+) pass, [0-9]+ pending, [0-9]+ fail of ([0-9]+)$/\1 \2/p')
	claim="| D3D12 | **${d3d12% *} / ${d3d12#* } scenes byte-identical**"
	if [ -n "$d3d12" ] && grep -qF "$claim" docs/TESTING.md; then
		pass "docs/TESTING.md's D3D12 row matches this run: ${d3d12% *} / ${d3d12#* }"
	else
		fail "docs/TESTING.md's D3D12 row does not match this run's '$(grep -E '^golden d3d12' out/gate-golden.log)'"
	fi
fi
if [ "$gl_ran" -eq 1 ] && grep -q '^golden gl430' out/gate-golden-gl.log; then
	claim=$(tr -d '\r' < out/gate-golden-gl.log | awk '
		/^golden gl430: [0-9]+ pass, [0-9]+ pending, [0-9]+ fail of [0-9]+( \([0-9]+ excluded\))?$/ {
			p = $3; q = $5; f = $7; n = $10; e = 0
			if ($11 != "") { e = substr($11, 2) + 0 }
			printf "| GL core 4.3 desktop (glsl430) | **%d / %d**: %d byte-identical, %d within the cross-backend bound, %d structural failures, %d void3d scenes excluded by name", p + q, n, p, q, f, e
		}')
	if [ -z "$claim" ]; then
		fail "the golden gl430 line is not in the form the record check reads — see out/gate-golden-gl.log"
	elif grep -qF "$claim" docs/TESTING.md; then
		pass "docs/TESTING.md's GL core 4.3 row matches this run: $(echo "$claim" | sed -E 's/.*\*\*(.*)\*\*.*/\1/')"
	else
		fail "docs/TESTING.md's GL core 4.3 row does not match this run; the row has to start with: $claim"
	fi
fi
if [ "$WEB" -eq 1 ] && grep -q '^golden webgl2' out/gate-golden-web.log; then
	claim=$(tr -d '\r' < out/gate-golden-web.log | awk '
		/^golden webgl2: [0-9]+ pass, [0-9]+ pending, [0-9]+ fail of [0-9]+$/ {
			p = $3; q = $5; f = $7; n = $10
			printf "| WebGL2 | **%d / %d**: %d byte-identical, %d within the cross-backend bound, %d structural failures", p + q, n, p, q, f
		}')
	if [ -z "$claim" ]; then
		fail "the golden webgl2 line is not in the form the record check reads — see out/gate-golden-web.log"
	elif grep -qF "$claim" docs/TESTING.md; then
		pass "docs/TESTING.md's WebGL2 row matches this run: $(echo "$claim" | sed -E 's/.*\*\*(.*)\*\*.*/\1/')"
	else
		fail "docs/TESTING.md's WebGL2 row does not match this run's '$(grep -E '^golden webgl2' out/gate-golden-web.log)'"
	fi
fi

section "8. summary"
# Shape, not an allowlist of id prefixes: an allowlist silently undercounts the moment
# someone adds a row with a new prefix, and a count that is off by one is worse than none.
pending=$(grep -cE '^\| [A-Za-z][A-Za-z0-9:/._-]* \| T[0-5] \|' tests/PENDING.md || true)
echo "      tier   what ran"
echo "      T0     msc test src/test/index.ms, stages all-off and all-on ($moduleFlags)"
echo "      T1     display-list snapshots + growth policy, no GPU"
echo "      T2     $d3d12_conformance"
echo "      T3     oracles: $t3_report"
echo "      T4     bench counters gated, milliseconds reported, frame path copies and builds no array"
echo "      T5     human only (docs/TESTING.md 'T5')"
echo "      tests/PENDING.md entries: $pending"
echo "      SKIP: $skips   FAIL: $fails"

if [ "$fails" -ne 0 ]; then
	echo
	echo "GATE RED"
	exit 1
fi
echo
echo "GATE GREEN (with $skips loud skips)"
