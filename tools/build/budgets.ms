// What void2d costs: the counters of its benches, the C its frame runs, and the modules a build
// leaves out.
import {
	Arg,
	BuildNode,
	Command,
	Executable,
	LazyPath,
	LtoMode,
	Optimize,
	addArgs,
	addArtifactArg,
	addFileArg,
	addPrefixedOutputDirectoryArg,
	executable,
	file,
	mscExe,
	path,
	resolved,
	systemCommand,
} from "std/build";
import { Screen, XVFB_SCREEN } from "./runs";

const BENCHES: [string, string[]][] = [
	["Ui", []],
	["Sprites", []],
	["Text", []],
	["Editor", []],
	["Scroll", []],
	["EditorTyping", []],
	["EditorBlink", []],
	["EditorChrome", ["voidSvg"]],
	["MaskRows", ["voidSvg"]],
	["TextEmoji", ["voidColourEmoji"]],
	["TextOutline", ["voidTextOutline"]],
	["TextSdf", ["voidSdfText"]],
];

// The judge opens its benches by name, and a built program's name holds its key.
const JUDGE_BENCHES =
	'mkdir -p "$1"; export BENCH_DIR=$1; judge=$2; shift 2; ' +
	'while [ $# -gt 0 ]; do cp "$2" "$BENCH_DIR/bench$1.exe" || exit 1; shift 2; done; ' +
	`if [ -n "$VOID_XVFB" ]; then "$VOID_XVFB" -a -s "${XVFB_SCREEN}" "$judge"; else "$judge"; fi`;

function counters(more: string[], what: string, inputs: LazyPath[], screen: Screen): BuildNode {
	const run = systemCommand(["bash", "-c", JUDGE_BENCHES, "benches"], {
		env: { VOID_QUIET_WINDOW: "1", VOID_XVFB: screen.xvfb },
		inputs,
		expectExitCode: 0,
		description: `bench counters match tests/bench/baseline.json${what}`,
	});
	const _dir = run.addPrefixedOutputDirectoryArg("", "benches");
	run.addArtifactArg(executable({ entry: path("../../tests/bench/check.ms") }));
	const built = (entry: string, defines: string[]): Executable =>
		executable({
			entry: path(`../../tests/bench/${entry}.ms`),
			defines: [...defines, ...more],
			optimize: Optimize.ReleaseSafe,
			// The counters are the same without it, and it is two thirds of a build.
			lto: LtoMode.None,
		});
	const together = built("benches", []);
	for (const [scene, defines] of BENCHES) {
		run.addArgs([scene]);
		run.addArtifactArg(defines.length == 0 ? together : built(`bench${scene}`, defines));
	}
	for (const node of screen.needs) {
		run.deps.push(node);
	}
	return run;
}

export function benchCounters(inputs: LazyPath[], screen: Screen): BuildNode[] {
	return [
		counters([], "", inputs, screen),
		counters(["voidProfiler"], ", with the profiler built in and hidden", inputs, screen),
	];
}

// A bench cannot see an allocation that moves no length, so the emitted C is read. The frame copies
// no array and builds none; what rebuilds or measures text copies none.
const FRAME: [string, string][] = [
	["sceneZclock", "tick"],
	["sceneZpresent", "present presentAt prepare drawScreen"],
	["renderZscan", "drawOrder lanesFor laneParent closeEnclosure"],
	["renderZwalk", "drawRow drawContent"],
	["renderZrow", "drawOwn emitNode emitStyledImage emitImage"],
	["renderZscopes", "pushMask"],
	["renderZsync", "syncOrder meshBounds"],
	["renderZlabel", "emitLabel emitCaret"],
	["renderZextents", "localBounds boxRenderBounds animFrame placedBounds showsEditing"],
	[
		"renderZtiles",
		"cellBounds appendTile quadTile rewriteTile emitTiles cellMatrix tileBounds drawnEnd " +
			"tileTint retileRow",
	],
	["renderZscaleGrid", "drawScaleGrid renderScaleGrid"],
	["renderZbox", "sharedGlyphView emitHollowBox"],
	["renderZcolours", "faded"],
	[
		"renderZmarks",
		"segmentBox emitRunBox emitRunLine emitDecorations neighbourSpan emitHighlights",
	],
	["renderZpatch", "retilable queueRetile"],
	["renderZlanes", "openLanes closeLanes remapLaneRows checkNoOverlap"],
	["nodeZchanges", "refreshOrder clearChanges settleTiles"],
	["nodeZnodeRef", "refOf liveRow"],
	["nodeZimage", "imageStyleOf"],
	["labelTextZplacement", "placementCurrent placementKey"],
	["labelTextZglyphs", "uvRect"],
	["labelTextZatlas", "markGlyphPageDrawn beginGlyphFrame glyphPageHandle"],
	["labelTextZcaret", "cursorShown"],
	["glyphAtlasZatlas", "tile"],
	["glyphAtlasZalone", "beginFrame"],
	["glyphAtlasZpages", "markDrawn pageHandle"],
	["displayListZcontext", "resetContext"],
	["displayListZgrow", "growTo"],
	["displayListZuiInstances", "pushUiInstance pushUiInstancePart pushClippedUi"],
	["displayListZspriteInstances", "pushSpriteInstance putSpriteInstance"],
	["displayListZvertices", "pushVertex repeatVertex"],
	["displayListZpainted", "copyPainted"],
	[
		"displayListZcommands",
		"recordProjectiveDraw recordUiDraw recordSpriteDraw startCommand recordClip",
	],
	["displayListZeffects", "pushEffect"],
	["displayListZlanes", "layLanes lanesReorderable laneSourceHolding"],
	["drawZbracket", "openBracket startContext"],
	["drawZreplay", "end2d flushTargets prepare drawScreen"],
	[
		"drawZinstances",
		"drawUiInstance drawUiInstancePart instancePartsAvailable drawSpriteAffine beginSprites " +
			"appendSprite rewriteSprite",
	],
	["drawZrun", "useRun openRun closeRun finishRecording splitRun closeLaneRun restoreLaneRun"],
	["drawZclip", "applyClip pushRoundedClip popClip"],
	["drawZeffects", "setEffect"],
	["drawZvertices", "drawMeshRange"],
	["drawZresume", "reopenLast"],
	["snap", "snapBoxEdges"],
	["boxInterior", "boxInterior stripsAround overlap"],
	["textLayoutZcaret", "lineBoxAt lineOfIndex"],
];
const REBUILD: [string, string][] = [
	["renderZsync", "shapeIfChanged"],
	["renderZwalk", "drawFiltered"],
	["labelTextZplacement", "placeLabel"],
	["labelTextZshaping", "shapeLabel"],
	["labelTextZtable", "releasePlacement"],
	["labelTextZdecorations", "runDecorations lineDecorations"],
	["labelTextZhighlights", "refreshSelection rowSpans rowEnd xOnRow"],
	["textLayoutZlayoutText", "layout wrapText"],
	["textLayoutZshapeText", "shapeText step"],
	["textLayoutZrowGlyphs", "pushLine forceCells breakAfter"],
	["textLayoutZtruncate", "pushTruncated"],
	["textLayoutZcodepoints", "decodeUtf8"],
	["textLayoutZgraphemeFaces", "assignFaces assignGrapheme graphemeFace"],
	["textLayoutZrowMetrics", "tallestFaces"],
	["grapheme", "breaksBefore"],
	["lineBreak", "lineBreaks unitBreak"],
	["glyphAtlasZacquire", "acquire"],
	["glyphAtlasZslots", "allocate placeOnPage reclaimPage"],
	["glyphAtlasZpages", "ensurePage"],
	["glyphAtlasZtiles", "release"],
];
const MEASURE: [string, string][] = [
	["renderZtextQueries", "textWidth textHeight shapedPayload"],
	["nodeZlabel", "labelRow"],
	["nodeZnodeRef", "requireKind"],
];
// A struct that holds no Vec copies only its references. The compiler copies these around a call that
// may run Texture.realloc, a closure that could write the borrowed source.
const VEC_FREE =
	"types:TextureSource types:Tile nodeZrecords:Content2D labelTextZrecords:PlacedLine " +
	"textLayoutZshapeStore:WrapSlot fontZfiles:LoadedPath fontZfiles:PeekedPath";

function keys(paths: [string, string][]): string {
	return paths
		.flatMap(([module, functions]): string[] =>
			functions.split(" ").map((name: string): string => `${module}:${name}`),
		)
		.join(" ");
}

const EMIT =
	'mkdir -p "$1" && cd "$1" && "$MSC" build "$2" --emit=c --cache-dir="$1/cache" && rm -rf "$1/cache"';
const READ =
	"reader=$1 dir=$2 frame=$3 copyOnly=$4 forbidden=$5 named=$6 vecFree=$7; " +
	'rows=$(awk -v frame="$frame" -v copyOnly="$copyOnly" -v forbidden="$forbidden" -v named="$named" ' +
	'-v vecFree="$vecFree" -f "$reader" "$dir"/out/debug/*srcZvoid2dZ*Oms.c) || exit 1; echo "$rows"; ' +
	'grep -q "^FOLLOWED " <<< "$rows" && ! grep -qE "^(UNREACHABLE|COPIED|ALLOCATED) " <<< "$rows"';

function reads(entry: string, words: string[], inputs: LazyPath[]): BuildNode {
	const emitted = systemCommand(["bash", "-c", EMIT, "emit"], {
		env: { MSC: mscExe() },
		inputs,
		expectExitCode: 0,
		description: `emit the C of ${entry}`,
	});
	const dir = emitted.addPrefixedOutputDirectoryArg("", "c");
	emitted.addArgs([path(`../../tests/bench/${entry}.ms`).resolved()]);
	const read = systemCommand(["bash", "-c", READ, "read"], {
		expectExitCode: 0,
		description: `the functions ${entry} runs copy no array and build none`,
	});
	read.addFileArg(path("../../scripts/allocation.awk"));
	read.addFileArg(dir);
	read.addArgs([...words, keys([...FRAME, ...REBUILD, ...MEASURE]), VEC_FREE]);
	return read;
}

export function allocations(inputs: LazyPath[]): BuildNode[] {
	return [
		reads("benchUi", [keys(FRAME), keys(REBUILD), ""], inputs),
		// textLayout returns the whole layout by value (docs/REVIEWS.md P3 F2).
		reads("benchText", ["", keys(MEASURE), "textLayout"], inputs),
	];
}

// The names msc gives src/void2d/colourEmoji and src/void2d/kb; a move of either fails here, because
// the build with the modules must show them.
const MODULE_OFF =
	'dir=$1 entry=$2; mkdir -p "$dir"; "$MSC" build "$entry" --release --cache-dir="$dir/c1" --output="$dir/off.exe" && ' +
	'"$MSC" build -d:voidColourEmoji -d:voidShaper "$entry" --release --cache-dir="$dir/c2" --output="$dir/on.exe" || exit 1; ' +
	'rm -rf "$dir/c1" "$dir/c2"; ' +
	'names() { if [ -f "$dir/$1.pdb" ]; then llvm-pdbutil dump -publics "$dir/$1.pdb"; else "$(command -v llvm-nm || command -v nm)" "$dir/$1.exe"; fi 2> /dev/null; }; ' +
	'count() { names "$1" | grep -cE "$2"; }; colour=$(count on srcZvoid2dZcolour) shaper=$(count on srcZvoid2dZkbZ) batcher=$(count off srcZvoid2dZbatcher); ' +
	'left=$(count off "srcZvoid2dZcolour|void2dGlyphSdf|srcZvoid2dZkbZ|srcZvoid2dZsprite|void2dGlyphFaceSprite"); ' +
	'off=$(wc -c < "$dir/off.exe") on=$(wc -c < "$dir/on.exe"); ' +
	'echo "with the modules: $colour colour and $shaper shaper symbols, $on bytes; without: $left of theirs, $batcher of the batcher, $off bytes"; ' +
	'[ "$colour" -gt 0 ] && [ "$shaper" -gt 0 ] && [ "$batcher" -gt 0 ] || { echo "no symbol read, so nothing is proven"; exit 1; }; ' +
	'[ "$left" -eq 0 ] && [ "$on" -gt "$off" ]';

export function modulesOff(inputs: LazyPath[]): BuildNode {
	const run: Command = systemCommand(["bash", "-c", MODULE_OFF, "modules"], {
		env: { MSC: mscExe() },
		inputs,
		expectExitCode: 0,
		description: "a build without the modules names none of them",
	});
	const _dir = run.addPrefixedOutputDirectoryArg("", "modules");
	run.addArgs([path("../../src/examples/main2d.ms").resolved()]);
	return run;
}
