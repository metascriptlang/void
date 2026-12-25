#!/bin/bash
# Runs one golden suite and holds its verdict to the lists and claims the repository keeps:
#
#   goldenJudge.sh exact d3d12                every scene byte-identical, and docs/TESTING.md says so
#   goldenJudge.sh bound gl|metal|webgl2|webgpu|ios  a scene that fails is a listed row of tests/PENDING.md, and
#                                             every listed one still fails
#   goldenJudge.sh bare d3d12|gl|metal        with every module off, only tests/golden/moduleRows.txt differ
set -u
cd "$(dirname "$0")/.."
rule=$1 backend=$2
log=out/golden-$rule-$backend.log
mkdir -p out

red() { echo "FAIL $*"; echo "the suite's log: $log"; exit 1; }

# minus <a> <b>: the words of a that b lacks.
minus() { comm -23 <(printf '%s\n' $1 | sort -u) <(printf '%s\n' $2 | sort -u) | grep . | tr '\n' ' '; }

claimed() { grep -qF "$1" docs/TESTING.md || red "docs/TESTING.md does not say what this run measured; its row has to start with: $1"; }

case "$rule $backend" in
	"exact d3d12") line=d3d12; sh scripts/golden.sh > "$log" 2>&1; ran=$? ;;
	"bound gl") line=gl430 row=conformance:gl430-pixel-centre; sh scripts/golden.sh --backend gl > "$log" 2>&1; ran=$? ;;
	"bound metal") line=metal row=conformance:metal-gpu-rounding; sh scripts/golden.sh --backend metal > "$log" 2>&1; ran=$? ;;
	"bound webgl2") line=webgl2 row=conformance:webgl2-pixel-centre; sh scripts/golden-web.sh > "$log" 2>&1; ran=$? ;;
	"bound webgpu") line=webgpu row=conformance:webgpu-pixel-centre; sh scripts/golden-web.sh --wgpu > "$log" 2>&1; ran=$? ;;
	"bound ios")
		line=metal row=conformance:metal-gpu-rounding
		rm -f out/golden-metal-ios-*.log
		bash scripts/iosDevice.sh golden "${VOID_IOS_DEVICE:-auto}" > out/golden-ios-run.log 2>&1
		ran=$?
		model=$(sed -n 's/^iosDevice: \(.*\) (.*), profile .*/\1/p' out/golden-ios-run.log | head -1)
		[ -n "$model" ] && [ -f "out/golden-metal-ios-$model.log" ] || { log=out/golden-ios-run.log; tail -5 "$log"; red "no iOS device ran the suite (exit $ran)"; }
		cp "out/golden-metal-ios-$model.log" "$log"
		;;
	"bare d3d12" | "bare gl" | "bare metal")
		line=${backend/gl/gl430}
		GOLDEN_DEFINES= sh scripts/golden.sh --backend "$backend" > "$log" 2>&1
		ran=$? ;;
	*) echo "goldenJudge.sh: no rule '$rule' for '$backend'" >&2; exit 2 ;;
esac
tr -d '\r' < "$log" > "$log.lf" && mv "$log.lf" "$log"
verdict=$(grep "^golden $line" "$log" | tail -1)
[ -n "$verdict" ] || { tail -15 "$log"; red "$rule $backend: the suite reached no verdict (exit $ran)"; }
failing=$(grep '^FAIL' "$log" | awk '{ print $2 }' | sort -u)

case "$rule" in
	exact)
		[ "$ran" -eq 0 ] || { grep '^FAIL' "$log"; red "$verdict"; }
		claimed "| D3D12 | **$(sed -nE 's/^golden d3d12: ([0-9]+) pass, [0-9]+ pending, [0-9]+ fail of ([0-9]+)$/\1 \/ \2/p' <<< "$verdict") scenes byte-identical**"
		;;
	bound)
		listed=$(grep -E "^\| $row " tests/PENDING.md | grep -oE '`[a-z]+/[A-Za-z0-9]+`' | tr -d '`' | sort -u)
		unlisted=$(minus "$failing" "$listed") graduated=$(minus "$listed" "$failing")
		[ -z "$unlisted" ] || { grep '^FAIL' "$log"; red "$backend: failures no row lists: $unlisted(tests/PENDING.md $row)"; }
		[ -z "$graduated" ] || red "$backend: listed scenes now pass: $graduated- delete them from tests/PENDING.md $row"
		;;
	bare)
		rows=$(tr -d '\r' < tests/golden/moduleRows.txt | sort -u)
		leaked=$(minus "$failing" "$rows") stale=$(minus "$rows" "$failing")
		[ -z "$leaked" ] || red "bare $backend: rows that need no module moved: $leaked(tests/golden/moduleRows.txt)"
		[ -z "$stale" ] || red "bare $backend: rows listed as needing a module match without one: $stale- drop them from tests/golden/moduleRows.txt"
		;;
esac
echo "PASS $rule $backend: $verdict"
