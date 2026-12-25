// T1 - the display list is assertable with no GPU (docs/TESTING.md "T1").
//
// Every claim in VOID2D.md "Frame shape" and "Order and batching" is a statement about a POD
// stream, not about pixels. Recorded as data it is assertable in `msc test`, in milliseconds,
// on every platform - and it is the only tier that can assert a *negative*: that nothing was
// uploaded, that no pass was opened, that a subtree contributed no vertices.
//
// **No GPU is touched here.** The tree walk records and stops; `finishRecording` closes the
// open run, and the replay - the one part that needs a device - is never called. That is not
// a trick: `void2dWhiteView()` on an unset batcher returns 0, `void2dFrameBegin` only resets
// statics, and nothing else on the recording path calls sokol. What it costs is that a scene
// needing a real resource cannot appear here: a filter allocates a render target and text
// needs a fontstash context, so neither is in a snapshot. Target ordering and nesting are
// asserted directly in `src/void2d/displayList.ms` instead, where they need no scene at all.
//
// A snapshot is regenerated with `VOID_SNAPSHOT=1` on the same run that compares, so the two
// can never drift apart (rexa's shape, `vim_spec.rs:855-857`).

import { readFile, writeFile, ensureDir } from "std/fs";
import { env } from "std/process";
import { GLYPH_GUTTER, GLYPH_PAGE_SIZE, dispose, release } from "../../src/void2d/glyphAtlas";
import { add } from "../../src/void2d/scene";
import { NodeRef, Scene2D, TextHighlight, TileCell } from "../../src/void2d/node";
import { sync, draw } from "../../src/void2d/render";
import {
	begin2d,
	beginTarget,
	endTarget,
	setEffect,
	drawRect,
	drawImage,
	finishRecording,
	frameEnd,
	uploadCount,
	growthTarget,
	currentRenderScale,
	setSceneSmooth,
	pushClip,
	pushRoundedClip,
	popClip,
	enterScope,
	leaveScope,
	roundClipOf,
} from "../../src/void2d/draw";
import { scissorRectOf, scopeAt, ScissorRect } from "../../src/void2d/coverage";
import {
	CMD_HOMOGRAPHY, CMD_SHADER, CMD_SHADER_BLOCK, COMMAND_FLOATS, SCOPE_FLOATS,
} from "../../src/void2d/commandFields";
import {
	commandCount, targetCommandCount, effectCount, pointCount, vertexCount, drawCommandCount,
	commandField, targetCommandField, effectField, vertexField, commandView,
	CMD_KIND, CMD_BREAK, CMD_VERTEX_OFFSET, CMD_VERTEX_COUNT, CMD_BLEND,
	CMD_SAMPLER, CMD_EFFECT, CMD_CLIP_X, CMD_CLIP_Y, CMD_CLIP_W, CMD_CLIP_H, CMD_RT_MODE,
	CMD_CLIP_U_X, CMD_CLIP_U_Y, CMD_CLIP_U_MIN, CMD_CLIP_U_MAX,
	CMD_CLIP_V_X, CMD_CLIP_V_Y, CMD_CLIP_V_MIN, CMD_CLIP_V_MAX,
	CMD_CLIP_ROUND_U, CMD_CLIP_ROUND_V, CMD_CLIP_RADII,
	EFFECT_GRADIENT_META, EFFECT_GRADIENT_PARAMS, EFFECT_GRADIENT_COLOR0,
	EFFECT_GRADIENT_COLOR1, EFFECT_GRADIENT_COLOR2,
	commandKindName, breakReasonName, SOURCE_PREMULTIPLIED,
	Pipeline, BreakReason, CMD_PIPELINE, CMD_INSTANCE_OFFSET, CMD_INSTANCE_COUNT,
	uiInstanceCount, spriteInstanceCount, spriteInstanceField, uiInstanceField, NO_EFFECT,
	uiInstanceWord, uiInstanceChannel, NO_INSTANCE_CLIP,
	targetDepth, currentContext, resolveScopes, DrawContext2D,
	useDefaultContext,
} from "../../src/void2d/displayList";
import {
	REC_SPRITE_AFFINE, REC_SPRITE_ORIGIN_SIZE, REC_SPRITE_UV, REC_SPRITE_COLOR,
	WORD_UI_AFFINE, WORD_UI_ORIGIN_SIZE, WORD_UI_UV_RADII, WORD_UI_BORDERS, WORD_UI_PARAMS0,
	WORD_UI_PARAMS1, WORD_UI_CLIP_RECT,
	WORD_UI_COLOR_FILL, WORD_UI_COLOR_BORDER, WORD_UI_COLOR_EXTRA, UI_WORDS,
} from "../../src/void2d/instanceLayout";
import { InstanceMode } from "../../src/void2d/instance";
import {
	Color, Tile, Vec2, rgba, tile, identity2d, emptyBounds, Smooth, vec2, trs2d,
	whiteTile,
} from "../../src/void2d/types";
import { BlendMode } from "../../src/gpu/state";
import { RenderTarget } from "../../src/gpu/target";
import { PixelFormat, contextGeneration } from "../../src/gpu/door";
import { TextLayout, TextRun, UnderlineStyle } from "../../src/void2d/textLayout";
import { nodeWidth } from "../../src/test/nodeTextHelpers";
import { DEFAULT_FONT, fontFace } from "../../src/void2d/font";
import { decorationMetrics } from "../../src/void2d/face";
import {
	BoxStyle, BoxShadow, CornerRadii, BorderWidths, linearFill, slashFill, checkerFill,
	ditheredFill, castShadows,
} from "../../src/void2d/boxStyle";
import {
	fillRect, fillGradientRectOklab, fillGradientRectStops, fillSlashRect, fillCheckerRect,
	fillTexRect, strokeLine, setAntialias,
} from "../../src/void2d/graphics";
import { colorMatrixGrayscale, NO_COLOR_MATRIX } from "../../src/void2d/effect";
import { GradientSpace } from "../../src/void2d/gradient";
import { ObjectFit, imageStyle } from "../../src/void2d/imageStyle";
import { approx, fakeTexture } from "../../src/test/helpers";
import { ImageId, ImageViewId } from "../../src/gpu/handles";
when (voidSvg) {
	import {
		IconId,
		acquireIconMask,
		iconHolds,
		iconRefusalReports,
		iconRefusals,
		iconTile,
		registerIcon,
	} from "../../src/void2d/icon";
	import { glyphAtlas } from "../../src/void2d/labelText";
	import { PICTURE_SETTLED_FRAMES } from "../../src/void2d/pictureMask";
}

when (voidProfiler) {
	import { OverlayMode } from "../../src/void2d/profiler";
	import {
		profilerOverlayFeed,
		profilerOverlaySetMode,
		profilerOverlayRecord,
	} from "../../src/void2d/profilerOverlay";
	import { fixtureProfiler, FIXTURE_BACKEND } from "../harness/profilerFixture";
}

const SNAPSHOT_DIR: string = "tests/displayList";

function unorm(i: int32, word: int32, channel: int32): float32 {
	return (uiInstanceChannel(i, word, channel) as float32) / 255.0;
}

// Fixed precision, because a snapshot that moves when a float prints differently cries wolf.
function f2(v: float32): string {
	const d: float64 = v as float64;
	const scaled: int32 = (d * 100.0 + (d >= 0.0 ? 0.5 : -0.5)) as int32;
	const sign: string = scaled < 0 ? "-" : "";
	const magnitude: int32 = scaled < 0 ? -scaled : scaled;
	const whole: int32 = magnitude / 100;
	const frac: int32 = magnitude % 100;
	const pad: string = frac < 10 ? "0" : "";
	return `${sign}${whole}.${pad}${frac}`;
}

function floats(i: int32, field: int32): string {
	return `${f2(commandField(i, field))},${f2(commandField(i, field + 1))},` +
		`${f2(commandField(i, field + 2))},${f2(commandField(i, field + 3))}`;
}

function roundedAt(i: int32): boolean {
	return commandField(i, CMD_CLIP_RADII) > 0.0 || commandField(i, CMD_CLIP_RADII + 1) > 0.0
		|| commandField(i, CMD_CLIP_RADII + 2) > 0.0 || commandField(i, CMD_CLIP_RADII + 3) > 0.0;
}

// One line per command, then one per vertex. The break reason is a word and not a number: a
// regression then names its own cause instead of leaving a count to be explained.
function formatStream(): string {
	let out: string = "";
	out = out + `commands ${commandCount()} draws ${drawCommandCount()}`
		+ ` vertices ${vertexCount()} uiInstances ${uiInstanceCount()}`
		+ ` spriteInstances ${spriteInstanceCount()}` + "\n";
	for (let i: int32 = 0; i < commandCount(); i++) {
		const kind: string = commandKindName(commandField(i, CMD_KIND) as int32);
		const why: string = breakReasonName(commandField(i, CMD_BREAK) as int32);
		out = out + `cmd ${i} ${kind} break:${why}`;
		out = out + ` view:${commandView(i)}`;
		out = out + ` blend:${commandField(i, CMD_BLEND) as int32}`;
		out = out + ` sampler:${commandField(i, CMD_SAMPLER) as int32}`;
		out = out + ` effect:${commandField(i, CMD_EFFECT) as int32}`;
		out = out + ` rt:${commandField(i, CMD_RT_MODE) as int32}`;
		// A run reads ONE stream, so the line names which and prints only that range.
		// Printing `verts:0+0` for an instanced run is how a snapshot stops being able to fail.
		if ((commandField(i, CMD_PIPELINE) as int32) == (Pipeline.Sprite as int32)) {
			out = out + ` pipe:sprite inst:${commandField(i, CMD_INSTANCE_OFFSET) as int32}`
				+ `+${commandField(i, CMD_INSTANCE_COUNT) as int32}`;
		} else if ((commandField(i, CMD_PIPELINE) as int32) == (Pipeline.Ui as int32)) {
			out = out + ` pipe:ui inst:${commandField(i, CMD_INSTANCE_OFFSET) as int32}`
				+ `+${commandField(i, CMD_INSTANCE_COUNT) as int32}`;
		} else {
			out = out + ` pipe:vertex verts:${commandField(i, CMD_VERTEX_OFFSET) as int32}`
				+ `+${commandField(i, CMD_VERTEX_COUNT) as int32}`;
		}
		out = out + ` clip:${f2(commandField(i, CMD_CLIP_X))},${f2(commandField(i, CMD_CLIP_Y))},` +
			`${f2(commandField(i, CMD_CLIP_W))},${f2(commandField(i, CMD_CLIP_H))}`;
		if (commandField(i, CMD_CLIP_U_MAX) > commandField(i, CMD_CLIP_U_MIN)) {
			out = out + ` edges:${f2(commandField(i, CMD_CLIP_U_X))},${f2(commandField(i, CMD_CLIP_U_Y))}`;
			out = out + `,${f2(commandField(i, CMD_CLIP_U_MIN))},${f2(commandField(i, CMD_CLIP_U_MAX))}`;
			out = out + ` ${f2(commandField(i, CMD_CLIP_V_X))},${f2(commandField(i, CMD_CLIP_V_Y))}`;
			out = out + `,${f2(commandField(i, CMD_CLIP_V_MIN))},${f2(commandField(i, CMD_CLIP_V_MAX))}`;
		}
		if (roundedAt(i)) {
			out = out + ` round:${floats(i, CMD_CLIP_ROUND_U)} ${floats(i, CMD_CLIP_ROUND_V)}`;
			out = out + ` radii:${floats(i, CMD_CLIP_RADII)}`;
		}
		if (commandField(i, CMD_SHADER) != 0.0) {
			out = out + ` shader:${commandField(i, CMD_SHADER) as int32}`
				+ ` block:${commandField(i, CMD_SHADER_BLOCK) as int32}`;
		}
		if (commandField(i, CMD_HOMOGRAPHY + 6) != 0.0 || commandField(i, CMD_HOMOGRAPHY + 7) != 0.0) {
			out = out + ` plane:${floats(i, CMD_HOMOGRAPHY)} ${floats(i, CMD_HOMOGRAPHY + 4)}`
				+ ` ${f2(commandField(i, CMD_HOMOGRAPHY + 8))}`;
		}
		out = out + "\n";
	}
	for (let i: int32 = 0; i < effectCount(); i++) {
		const kind: int32 = effectField(i, EFFECT_GRADIENT_META) as int32;
		if (kind == 0) { continue; }
		out = out + `fx ${i} gradient:${kind}`;
		out = out + ` space:${effectField(i, EFFECT_GRADIENT_META + 1) as int32}`;
		out = out + ` dither:${effectField(i, EFFECT_GRADIENT_META + 2) as int32}`;
		out = out + ` middle:${f2(effectField(i, EFFECT_GRADIENT_META + 3))}`;
		out = out + ` params:${f2(effectField(i, EFFECT_GRADIENT_PARAMS))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_PARAMS + 1))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_PARAMS + 2))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_PARAMS + 3))}`;
		out = out + ` c0:${f2(effectField(i, EFFECT_GRADIENT_COLOR0))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_COLOR0 + 1))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_COLOR0 + 2))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_COLOR0 + 3))}`;
		out = out + ` c1:${f2(effectField(i, EFFECT_GRADIENT_COLOR1))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_COLOR1 + 1))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_COLOR1 + 2))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_COLOR1 + 3))}`;
		out = out + ` c2:${f2(effectField(i, EFFECT_GRADIENT_COLOR2))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_COLOR2 + 1))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_COLOR2 + 2))}`;
		out = out + `,${f2(effectField(i, EFFECT_GRADIENT_COLOR2 + 3))}`;
		out = out + "\n";
	}
	for (let i: int32 = 0; i < vertexCount(); i++) {
		out = out + `v ${i} ${f2(vertexField(i, 0))} ${f2(vertexField(i, 1))}`;
		out = out + ` uv ${f2(vertexField(i, 2))} ${f2(vertexField(i, 3))}`;
		out = out + ` rgba ${f2(vertexField(i, 4))} ${f2(vertexField(i, 5))} ` +
			`${f2(vertexField(i, 6))} ${f2(vertexField(i, 7))}`;
		out = out + "\n";
	}
	// One line per UI instance, and it prints the mode: P2's whole thesis is that a card, a
	// label and an image differ by one float in one stream, so the float that says which is
	// the one a snapshot must not leave out.
	for (let i: int32 = 0; i < uiInstanceCount(); i++) {
		out = out + `u ${i} mode ${uiInstanceField(i, WORD_UI_PARAMS0) as int32}`;
		out = out + ` affine`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_AFFINE))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_AFFINE + 1))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_AFFINE + 2))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_AFFINE + 3))}`;
		out = out + ` at`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_ORIGIN_SIZE))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 1))}`;
		out = out + ` size`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 2))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 3))}`;
		if (uiInstanceField(i, WORD_UI_PARAMS0) as int32 == InstanceMode.Glyph as int32) {
			// A glyph's UV is where the atlas happened to pack it, which depends on every
			// label the process shaped before; its extent in texels is what the display list owns.
			const page: float32 = GLYPH_PAGE_SIZE as float32;
			const u0: float32 = uiInstanceField(i, WORD_UI_UV_RADII);
			const v0: float32 = uiInstanceField(i, WORD_UI_UV_RADII + 1);
			const u1: float32 = uiInstanceField(i, WORD_UI_UV_RADII + 2);
			const v1: float32 = uiInstanceField(i, WORD_UI_UV_RADII + 3);
			out = out + ` tile ${f2((u1 - u0) * page)} ${f2((v1 - v0) * page)}`;
		} else {
			out = out + ` uvr`;
			out = out + ` ${f2(uiInstanceField(i, WORD_UI_UV_RADII))}`;
			out = out + ` ${f2(uiInstanceField(i, WORD_UI_UV_RADII + 1))}`;
			out = out + ` ${f2(uiInstanceField(i, WORD_UI_UV_RADII + 2))}`;
			out = out + ` ${f2(uiInstanceField(i, WORD_UI_UV_RADII + 3))}`;
		}
		out = out + ` border`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_BORDERS))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_BORDERS + 1))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_BORDERS + 2))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_BORDERS + 3))}`;
		// The two param lanes are where a mode's meaning lives - the shadow's half extents
		// and blur in one, its offset in the other - and a lane swap here is invisible to
		// every other field. The offset-lane swap shipped a golden whose shadow hugged the
		// box un-offset; this line is what makes the next one a snapshot diff.
		out = out + ` params`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_PARAMS0 + 1))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_PARAMS0 + 2))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_PARAMS0 + 3))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_PARAMS1))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_PARAMS1 + 1))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_PARAMS1 + 2))}`;
		out = out + ` ${f2(uiInstanceField(i, WORD_UI_PARAMS1 + 3))}`;
		out = out + ` clip`;
		if (uiInstanceField(i, WORD_UI_CLIP_RECT + 2) == NO_INSTANCE_CLIP) {
			out = out + ` -`;
		} else {
			for (let k: int32 = 0; k < 4; k++) {
				out = out + ` ${f2(uiInstanceField(i, WORD_UI_CLIP_RECT + k))}`;
			}
		}
		out = out + ` fill`;
		out = out + ` ${f2(unorm(i, WORD_UI_COLOR_FILL, 0))}`;
		out = out + ` ${f2(unorm(i, WORD_UI_COLOR_FILL, 1))}`;
		out = out + ` ${f2(unorm(i, WORD_UI_COLOR_FILL, 2))}`;
		out = out + ` ${f2(unorm(i, WORD_UI_COLOR_FILL, 3))}`;
		out = out + ` edge`;
		out = out + ` ${f2(unorm(i, WORD_UI_COLOR_BORDER, 0))}`;
		out = out + ` ${f2(unorm(i, WORD_UI_COLOR_BORDER, 1))}`;
		out = out + ` ${f2(unorm(i, WORD_UI_COLOR_BORDER, 2))}`;
		out = out + ` ${f2(unorm(i, WORD_UI_COLOR_BORDER, 3))}`;
		out = out + "\n";
	}
	for (let i: int32 = 0; i < spriteInstanceCount(); i++) {
		out = out + `s ${i}`;
		out = out + ` affine`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_AFFINE))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_AFFINE + 1))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_AFFINE + 2))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_AFFINE + 3))}`;
		out = out + ` at`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_ORIGIN_SIZE))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_ORIGIN_SIZE + 1))}`;
		out = out + ` size`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_ORIGIN_SIZE + 2))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_ORIGIN_SIZE + 3))}`;
		out = out + ` uv`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_UV))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_UV + 1))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_UV + 2))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_UV + 3))}`;
		out = out + ` rgba`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_COLOR))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_COLOR + 1))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_COLOR + 2))}`;
		out = out + ` ${f2(spriteInstanceField(i, REC_SPRITE_COLOR + 3))}`;
		out = out + "\n";
	}
	return out;
}

// Record one scene and stop. No pass is opened and no upload happens, which is the point.
function record(root: NodeRef, w: float32, h: float32, dpi: float32): string {
	setSceneSmooth(true);
	begin2d(w, h, dpi);
	root.sync(identity2d(), true);
	root.draw(1.0, w, h);
	finishRecording();
	const text: string = formatStream();
	frameEnd();
	return text;
}

test "scene smoothing seeds the first run before recording begins" {
	// begin2d records into the default context, whichever the test before left current.
	useDefaultContext();
	setSceneSmooth(false);
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const root = s.rect(8.0, 8.0, rgba(1.0, 1.0, 1.0, 1.0));
	begin2d(16.0, 16.0, 1.0);
	root.sync(identity2d(), true);
	root.draw(1.0, 16.0, 16.0);
	finishRecording();
	assert commandCount() == 1;
	assert commandField(0, CMD_BREAK) == (BreakReason.First as int32) as float32;
	assert commandField(0, CMD_SAMPLER) == 0.0;
	frameEnd();
	setSceneSmooth(true);
}

function snapshot(name: string, actual: string): boolean {
	const path: string = `${SNAPSHOT_DIR}/${name}.txt`;
	if (env.get("VOID_SNAPSHOT").equals("1")) {
		ensureDir(SNAPSHOT_DIR);
		writeFile(path, actual);
		console.log(`SNAPSHOT wrote ${path}`);
		return true;
	}
	const stored = readFile(path);
	if (!stored.ok) {
		console.log(`FAIL ${path} is missing - run with VOID_SNAPSHOT=1 to write it`);
		return false;
	}
	if (stored.value.equals(actual)) { return true; }
	console.log(`FAIL ${path} differs from what the tree recorded`);
	const want = stored.value.split("\n");
	const got = actual.split("\n");
	const n: int32 = (want.length as int32) > (got.length as int32)
		? want.length as int32
		: got.length as int32;
	let shown: int32 = 0;
	for (let i: int32 = 0; i < n && shown < 8; i++) {
		const a: string = i < (want.length as int32) ? want[i] : "<missing>";
		const b: string = i < (got.length as int32) ? got[i] : "<missing>";
		if (a.equals(b)) { continue; }
		console.log(`  line ${i} stored: ${a}`);
		console.log(`  line ${i} now:    ${b}`);
		shown = shown + 1;
	}
	return false;
}

// ===== the scenes =====

// Painter order: three siblings and a child, drawn in array order, each a later range in one
// shared vertex stream. A reordering shows up as the ranges swapping.
function orderScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(10.0, 10.0, rgba(1.0, 0.0, 0.0, 1.0)).at(0.0, 0.0));
	const middle = s.add(s.rect(10.0, 10.0, rgba(0.0, 1.0, 0.0, 1.0)).at(20.0, 0.0));
	middle.addChild(s.rect(4.0, 4.0, rgba(0.0, 0.0, 1.0, 1.0)).at(1.0, 1.0));
	s.add(s.rect(10.0, 10.0, rgba(1.0, 1.0, 0.0, 1.0)).at(40.0, 0.0));
	return s.refOf(s.root);
}

// One batch per reason: the same geometry with one piece of state different each time, so
// every command in the snapshot carries a `break:` word.
//
// A limit of that field the snapshot makes visible: `cmd 2` reads `break:blend` although the
// first thing to change for that node was its sampler. `emitNode` calls `setSampler` before
// `useState`, so two state changes land back to back with no vertex between them; the run the
// first one opened is empty, `closeRun` records nothing for it, and the reason that survives
// is the *last* cause rather than the first. The field is therefore "a reason", not "the only
// reason" - enough to name a regression, not enough to conclude from alone.
function breaksScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(8.0, 8.0, rgba(1.0, 0.0, 0.0, 1.0)).at(0.0, 0.0));
	const added = s.add(s.rect(8.0, 8.0, rgba(0.0, 1.0, 0.0, 1.0)).at(10.0, 0.0));
	added.setBlend(BlendMode.Add);
	const nearest = s.add(s.rect(8.0, 8.0, rgba(0.0, 0.0, 1.0, 1.0)).at(20.0, 0.0));
	nearest.setSmooth(Smooth.Off);
	const wrapped = s.add(s.rect(8.0, 8.0, rgba(1.0, 1.0, 0.0, 1.0)).at(30.0, 0.0));
	wrapped.setTileWrap(true);
	const firstView = s.add(s.sprite(tile(fakeTexture(11), 8.0, 8.0)).at(40.0, 0.0));
	firstView.setSmooth(Smooth.On);
	const secondView = s.add(s.sprite(tile(fakeTexture(12), 8.0, 8.0)).at(50.0, 0.0));
	secondView.setSmooth(Smooth.On);
	return s.refOf(s.root);
}

// A Mask records a scissor, its children inherit it, and the clip is given back afterwards.
function clipScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(6.0, 6.0, rgba(1.0, 0.0, 0.0, 1.0)).at(0.0, 0.0));
	const m = s.mask(24.0, 16.0).at(10.0, 4.0);
	m.addChild(s.rect(40.0, 40.0, rgba(0.0, 1.0, 0.0, 1.0)).at(0.0, 0.0));
	s.add(m);
	s.add(s.rect(6.0, 6.0, rgba(0.0, 0.0, 1.0, 1.0)).at(60.0, 0.0));
	return s.refOf(s.root);
}
function rotatedClipScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const m = s.mask(40.0, 24.0).at(44.0, 24.0);
	m.setPivot(20.0, 12.0);
	m.setRotation(0.4);
	m.addChild(s.rect(80.0, 64.0, rgba(0.0, 1.0, 0.0, 1.0)).at(-20.0, -20.0));
	s.add(m);
	return s.refOf(s.root);
}

function culledListScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const m = s.mask(200.0, 90.0).at(28.0, 30.0);
	for (let i: int32 = 0; i < 40; i++) {
		m.addChild(s.rect(190.0, 18.0, rgba(0.0, 1.0, 0.0, 1.0))
			.at(5.0, (i as float32) * 22.0 - 240.0));
	}
	s.add(m);
	return s.refOf(s.root);
}

function boxStyleScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const box = s.add(s.rect(40.0, 28.0, rgba(0.2, 0.4, 0.6, 0.8)).at(16.0, 12.0));
	box.setAlpha(0.5);
	box.setBoxStyle(BoxStyle.create(
		{ topLeft: 2.0, topRight: 4.0, bottomRight: 6.0, bottomLeft: 8.0 },
		{ left: 1.0, top: 2.0, right: 3.0, bottom: 4.0 },
		rgba(0.9, 0.7, 0.5, 0.6),
	).dashed());
	return s.refOf(s.root);
}

function snapScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(40.4, 28.75, rgba(0.9, 0.4, 0.3, 1.0)).at(16.3, 12.6));
	const boxed = s.add(s.rect(30.0, 20.0, rgba(0.3, 0.5, 0.9, 1.0)).at(64.35, 16.8));
	boxed.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(4.0),
		{ left: 0.8, top: 1.3, right: 0.0, bottom: 2.2 },
		rgba(0.95, 0.95, 1.0, 1.0),
	));
	return s.refOf(s.root);
}

function glyphScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const card = s.add(s.rect(64.0, 40.0, rgba(0.2, 0.4, 0.6, 0.8)).at(8.0, 6.0));
	card.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(6.0),
		BorderWidths.uniform(2.0),
		rgba(0.9, 0.9, 0.95, 1.0),
	));
	s.add(s.label("Hi void", 16.0, rgba(0.95, 0.96, 1.0, 1.0)).at(16.0, 14.0));
	return s.refOf(s.root);
}

function boxShadowScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const box = s.add(s.rect(40.0, 28.0, rgba(0.2, 0.4, 0.6, 0.8)).at(16.0, 12.0));
	box.setBoxStyle(BoxStyle.create(
		{ topLeft: 4.0, topRight: 6.0, bottomRight: 8.0, bottomLeft: 10.0 },
		BorderWidths.uniform(1.0),
		rgba(0.9, 0.9, 0.95, 1.0),
	).castShadow(rgba(0.0, 0.0, 0.1, 0.5), 3.0, 2.0, 1.0));
	const well = s.add(s.rect(36.0, 22.0, rgba(0.85, 0.88, 0.94, 1.0)).at(64.0, 16.0));
	well.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(5.0),
		BorderWidths.uniform(0.0),
		rgba(0.0, 0.0, 0.0, 0.0),
	).castInsetShadow(rgba(0.0, 0.0, 0.05, 0.6), 2.5));
	return s.refOf(s.root);
}

function shadowOnlyVisibleScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const box = s.add(s.rect(20.0, 20.0, rgba(0.2, 0.4, 0.6, 0.8)).at(104.0, 10.0));
	box.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(4.0),
		BorderWidths.uniform(0.0),
		rgba(0.0, 0.0, 0.0, 0.0),
	).castShadow(rgba(0.0, 0.0, 0.0, 0.8), 3.0, -6.0, 0.0));
	return s.refOf(s.root);
}

function gradientScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const g = s.add(s.graphics());
	g.fillRect(0.0, 0.0, 8.0, 8.0, rgba(0.2, 0.3, 0.4, 1.0));
	g.fillGradientRectOklab(10.0, 0.0, 16.0, 8.0,
		rgba(1.0, 0.0, 0.0, 1.0), rgba(0.0, 0.0, 1.0, 0.8), 0.0);
	g.fillGradientRectStops(28.0, 0.0, 16.0, 8.0,
		rgba(0.0, 0.0, 0.0, 1.0), rgba(0.5, 0.7, 0.2, 0.9),
		rgba(1.0, 1.0, 1.0, 0.7), 0.35, 0.0, GradientSpace.Srgb);
	g.fillSlashRect(46.0, 0.0, 16.0, 8.0,
		rgba(0.1, 0.1, 0.1, 1.0), rgba(0.8, 0.6, 0.2, 1.0), 6.0, 2.0);
	g.fillCheckerRect(64.0, 0.0, 16.0, 8.0,
		rgba(0.2, 0.2, 0.2, 1.0), rgba(0.8, 0.8, 0.8, 1.0), 4.0);
	return s.refOf(s.root);
}
function imageStyleScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const image = s.sprite(tile(fakeTexture(17), 200.0, 100.0)).at(10.0, 12.0);
	image.setSize(100.0, 80.0);
	image.setImageStyle(imageStyle(
		{ topLeft: 3.0, topRight: 6.0, bottomRight: 9.0, bottomLeft: 12.0 },
		true,
		ObjectFit.Cover,
	));
	s.add(image);
	return s.refOf(s.root);
}
function premultipliedStyleScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const radii = CornerRadii.uniform(4.0);
	const straight = s.sprite(tile(fakeTexture(17), 32.0, 32.0)).at(0.0, 0.0);
	straight.setImageStyle(imageStyle(radii, true, ObjectFit.Cover));
	s.add(straight);
	const premultiplied = s.sprite(tile(fakeTexture(18), 32.0, 32.0).premultiplied()).at(40.0, 0.0);
	premultiplied.setImageStyle(imageStyle(radii, true, ObjectFit.Cover));
	s.add(premultiplied);
	return s.refOf(s.root);
}
function textPrimitiveScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.underline(72.0, 2.0, rgba(0.9, 0.3, 0.2, 1.0), false).at(8.0, 8.0));
	const wave = s.add(s.underline(84.0, 3.0, rgba(0.3, 0.7, 1.0, 0.8), true).at(8.0, 18.0));
	wave.setRotation(0.2);
	s.add(s.selection(80.0, 18.0, rgba(0.2, 0.5, 0.9, 0.65),
		-6.0, 58.0, 12.0, 92.0).at(28.0, 42.0));
	return s.refOf(s.root);
}
function tileAt(x: float32, y: float32, t: Tile): TileCell {
	return {
		x: x, y: y, tile: t, color: rgba(1.0, 1.0, 1.0, 1.0), scaleX: 1.0, scaleY: 1.0,
		rotation: 0.0, skew: 0.0,
	};
}
function tileGroupScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const map = s.add(s.tileGroup()).at(10.0, 5.0);
	map.setColor(rgba(1.0, 0.5, 1.0, 1.0)).setAlpha(0.5);
	const turned: Tile = { ...tile(fakeTexture(11), 8.0, 8.0), dx: -4.0, dy: -4.0 };
	const cells: TileCell[] = [
		tileAt(0.0, 0.0, tile(fakeTexture(11), 8.0, 8.0)),
		{ ...tileAt(8.0, 0.0, tile(fakeTexture(11), 8.0, 8.0)), color: rgba(1.0, 0.0, 0.0, 1.0) },
		tileAt(16.0, 0.0, { ...tile(fakeTexture(12), 8.0, 8.0), u0: 0.5 }),
		{ ...tileAt(28.0, 4.0, turned), scaleX: 2.0, scaleY: 0.5, rotation: 1.5707963 },
		tileAt(40.0, 0.0, tile(fakeTexture(12), 8.0, 8.0)),
	];
	map.setTiles(cells);
	map.setRange(0, 4);
	const keyed = s.add(s.tileGroup()).at(10.0, 30.0);
	keyed.setColorAdd(rgba(0.1, 0.0, 0.0, 0.0));
	const plain: TileCell[] = [tileAt(0.0, 0.0, tile(fakeTexture(13), 4.0, 4.0))];
	keyed.setTiles(plain);
	return s.refOf(s.root);
}


test "T1 snapshot: painter order" {
	assert snapshot("order", record(orderScene(), 128.0, 64.0, 1.0));
}

test "T1 snapshot: every batch names why it broke" {
	assert snapshot("breaks", record(breaksScene(), 128.0, 64.0, 1.0));
}

test "T1 snapshot: a tile group draws its range as one sprite run per texture, in order" {
	assert snapshot("tileGroup", record(tileGroupScene(), 128.0, 64.0, 1.0));
}

test "T1 snapshot: a Mask scissors its children and gives the clip back" {
	assert snapshot("clip", record(clipScene(), 128.0, 64.0, 1.0));
}

test "T1 production emitters reach every batch-break reason" {
	const breaks: string = record(breaksScene(), 128.0, 64.0, 1.0);
	assert breaks.indexOf("break:first") >= 0;
	assert breaks.indexOf("break:view") >= 0;
	assert breaks.indexOf("break:blend") >= 0;
	assert breaks.indexOf("break:sampler") >= 0;
	assert breaks.indexOf("break:pipeline") >= 0;
	assert record(gradientScene(), 128.0, 64.0, 1.0).indexOf("break:effect") >= 0;
	assert record(rotatedClipScene(), 128.0, 64.0, 1.0).indexOf("break:clip") >= 0;

	setSceneSmooth(true);
	begin2d(16.0, 16.0, 1.5);
	assert currentRenderScale() == 1.5;
	const target: RenderTarget = {
		width: 16,
		height: 16,
		format: PixelFormat.Rgba8,
		sampled: true,
		image: 1 as ImageId,
		attachment: 2 as ImageViewId,
		texture: 3 as ImageViewId,
		generation: contextGeneration(),
		closed: false,
	};
	beginTarget(target, 16.0, 16.0, 1.25, 0.0, 0.0, rgba(0.0, 0.0, 0.0, 0.0));
	assert currentRenderScale() == 1.25;
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const targetRoot = s.rect(8.0, 8.0, rgba(1.0, 1.0, 1.0, 1.0));
	targetRoot.sync(identity2d(), true);
	targetRoot.draw(1.0, 16.0, 16.0);
	endTarget();
	assert currentRenderScale() == 1.5;
	finishRecording();
	assert targetCommandCount() == 3;
	assert targetCommandField(1, CMD_BREAK) == (BreakReason.Barrier as int32) as float32;
	assert targetCommandField(1, CMD_RT_MODE) == 1.25;
	frameEnd();
}

function effectTestTarget(): RenderTarget {
	return {
		width: 16,
		height: 16,
		format: PixelFormat.Rgba8,
		sampled: true,
		image: 1 as ImageId,
		attachment: 2 as ImageViewId,
		texture: 3 as ImageViewId,
		generation: contextGeneration(),
		closed: false,
	};
}

test "a colour effect drawn before a target does not reach the draw after it" {
	const none = rgba(0.0, 0.0, 0.0, 0.0);
	const white = rgba(1.0, 1.0, 1.0, 1.0);
	begin2d(16.0, 16.0, 1.0);
	setEffect(colorMatrixGrayscale(1.0), none, none);
	drawRect(vec2(0.0, 0.0), vec2(4.0, 4.0), white, BlendMode.Alpha);
	beginTarget(effectTestTarget(), 16.0, 16.0, 1.0, 0.0, 0.0, none);
	setEffect(NO_COLOR_MATRIX, none, none);
	drawRect(vec2(0.0, 0.0), vec2(4.0, 4.0), white, BlendMode.Alpha);
	endTarget();
	setEffect(NO_COLOR_MATRIX, none, none);
	drawImage(
		tile(fakeTexture(11), 8.0, 8.0).premultiplied(),
		vec2(4.0, 4.0),
		vec2(8.0, 8.0),
		white,
		BlendMode.Alpha,
	);
	finishRecording();
	assert commandField(0, CMD_EFFECT) != (NO_EFFECT as float32);
	assert commandField(commandCount() - 1, CMD_EFFECT) == (NO_EFFECT as float32);
	frameEnd();
}

test "a colour effect inside a target is recorded when the draw before the target had it" {
	const none = rgba(0.0, 0.0, 0.0, 0.0);
	const white = rgba(1.0, 1.0, 1.0, 1.0);
	begin2d(16.0, 16.0, 1.0);
	setEffect(colorMatrixGrayscale(1.0), none, none);
	drawRect(vec2(0.0, 0.0), vec2(4.0, 4.0), white, BlendMode.Alpha);
	beginTarget(effectTestTarget(), 16.0, 16.0, 1.0, 0.0, 0.0, none);
	setEffect(colorMatrixGrayscale(1.0), none, none);
	drawRect(vec2(0.0, 0.0), vec2(4.0, 4.0), white, BlendMode.Alpha);
	endTarget();
	finishRecording();
	assert targetCommandCount() == 3;
	assert targetCommandField(1, CMD_EFFECT) != (NO_EFFECT as float32);
	frameEnd();
}

test "a target nested past the save slots ends its own bracket, not the one around it" {
	const none = rgba(0.0, 0.0, 0.0, 0.0);
	const white = rgba(1.0, 1.0, 1.0, 1.0);
	begin2d(16.0, 16.0, 1.0);
	setEffect(colorMatrixGrayscale(1.0), none, none);
	drawRect(vec2(0.0, 0.0), vec2(4.0, 4.0), white, BlendMode.Alpha);
	for (let i: int32 = 0; i < 9; i++) {
		beginTarget(effectTestTarget(), 16.0, 16.0, 1.0, 0.0, 0.0, none);
	}
	for (let i: int32 = 0; i < 8; i++) { endTarget(); }
	assert targetDepth() == 1;
	drawRect(vec2(0.0, 0.0), vec2(4.0, 4.0), white, BlendMode.Alpha);
	endTarget();
	assert targetDepth() == 0;
	finishRecording();
	assert commandCount() == 1;
	frameEnd();
}

test "nine nested targets each record their own block" {
	const none = rgba(0.0, 0.0, 0.0, 0.0);
	begin2d(16.0, 16.0, 1.0);
	for (let i: int32 = 0; i < 9; i++) {
		beginTarget(effectTestTarget(), 16.0, 16.0, 1.0, 0.0, 0.0, none);
	}
	assert targetDepth() == 9;
	drawRect(vec2(0.0, 0.0), vec2(4.0, 4.0), rgba(1.0, 1.0, 1.0, 1.0), BlendMode.Alpha);
	for (let i: int32 = 0; i < 9; i++) { endTarget(); }
	finishRecording();
	assert targetDepth() == 0;
	assert targetCommandCount() == 19;
	frameEnd();
}

test "T1 snapshot: a rotated Mask carries four exact edge distances" {
	assert snapshot("rotatedClip", record(rotatedClipScene(), 128.0, 64.0, 1.0));
}

function affineMaskScene(sx: float32, nested: boolean, outside: boolean): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const parent = s.add(s.group().at(150.0, 40.0));
	parent.setScaleX(sx);
	const mask = parent.addChild(s.mask(40.0, 20.0));
	mask.setRotation(0.4);
	const clip = nested ? mask.addChild(s.mask(20.0, 10.0).at(10.0, 5.0)) : mask;
	clip.addChild(s.rect(80.0, 40.0, rgba(0.0, 1.0, 0.0, 1.0)).at(-20.0, -10.0));
	if (outside) {
		mask.addChild(s.rect(1.0, 2.0, rgba(1.0, 0.0, 0.0, 1.0)).at(42.0, 9.0));
	}
	return s.refOf(s.root);
}

function affineMaskAccepts(sx: float32, x: float32, y: float32): boolean {
	const world = trs2d(150.0, 40.0, 0.0, sx, 1.0) * trs2d(0.0, 0.0, 0.4, 1.0, 1.0);
	const p: Vec2 = vec2(x, y) * world;
	for (let i: int32 = 0; i < commandCount(); i++) {
		if (commandField(i, CMD_INSTANCE_COUNT) <= 0.0) { continue; }
		const u: float32 = p.x * commandField(i, CMD_CLIP_U_X)
			+ p.y * commandField(i, CMD_CLIP_U_Y);
		const v: float32 = p.x * commandField(i, CMD_CLIP_V_X)
			+ p.y * commandField(i, CMD_CLIP_V_Y);
		return u >= commandField(i, CMD_CLIP_U_MIN) - 0.0001
			&& u <= commandField(i, CMD_CLIP_U_MAX) + 0.0001
			&& v >= commandField(i, CMD_CLIP_V_MIN) - 0.0001
			&& v <= commandField(i, CMD_CLIP_V_MAX) + 0.0001;
	}
	return false;
}

function affineMaskMatchesLocal(sx: float32): boolean {
	record(affineMaskScene(sx, false, false), 320.0, 160.0, 1.0);
	return uiInstanceCount() == 1
		&& affineMaskAccepts(sx, 20.0, 10.0)
		&& affineMaskAccepts(sx, 0.5, 0.5)
		&& affineMaskAccepts(sx, 39.5, 19.5)
		&& !affineMaskAccepts(sx, 42.0, 10.0)
		&& !affineMaskAccepts(sx, -2.0, 10.0)
		&& !affineMaskAccepts(sx, 20.0, 22.0)
		&& !affineMaskAccepts(sx, 20.0, -2.0);
}

test "T1 stretched-parent rotated Mask rejects points outside every true edge" {
	assert affineMaskMatchesLocal(2.0);
}

test "T1 compressed-parent rotated Mask rejects points outside every true edge" {
	assert affineMaskMatchesLocal(0.5);
}

test "T1 reflected-parent rotated Mask keeps the true half-planes" {
	assert affineMaskMatchesLocal(-2.0);
}

test "T1 orthogonal rotated Mask keeps its true half-planes" {
	assert affineMaskMatchesLocal(1.0);
}

test "T1 same-axis nested sheared Masks intersect their true half-planes" {
	record(affineMaskScene(2.0, true, false), 320.0, 160.0, 1.0);
	assert uiInstanceCount() == 1;
	assert affineMaskAccepts(2.0, 20.0, 10.0);
	assert !affineMaskAccepts(2.0, 32.0, 10.0);
	assert !affineMaskAccepts(2.0, 8.0, 10.0);
	assert !affineMaskAccepts(2.0, 20.0, 17.0);
	assert !affineMaskAccepts(2.0, 20.0, 3.0);
}

test "T1 sheared Mask culls a child outside its true edge but inside its AABB" {
	record(affineMaskScene(2.0, false, true), 320.0, 160.0, 1.0);
	assert uiInstanceCount() == 1;
}

test "T1 active-clip culling drops rows outside a Mask" {
	record(culledListScene(), 256.0, 150.0, 1.0);
	assert uiInstanceCount() == 4;
}

function disjointMaskScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const outer = s.mask(100.0, 60.0).at(0.0, 0.0);
	const inner = s.mask(40.0, 40.0).at(150.0, 10.0);
	inner.addChild(s.rect(100.0, 20.0, rgba(0.0, 1.0, 0.0, 1.0)).at(-60.0, 0.0));
	outer.addChild(inner);
	s.add(outer);
	return s.refOf(s.root);
}

function leftMaskScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const m = s.mask(100.0, 40.0).at(-200.0, 10.0);
	m.addChild(s.rect(200.0, 20.0, rgba(0.0, 1.0, 0.0, 1.0)).at(50.0, 0.0));
	s.add(m);
	return s.refOf(s.root);
}

function clipWidthOfInstance(i: int32): float32 {
	return uiInstanceField(i, WORD_UI_CLIP_RECT + 2) - uiInstanceField(i, WORD_UI_CLIP_RECT);
}

test "T1 a Mask nested outside its parent's clip draws none of its children" {
	record(disjointMaskScene(), 256.0, 150.0, 1.0);
	assert uiInstanceCount() == 0;
}

function scissoredDrawArea(fbW: float32, fbH: float32): int32 {
	const l: DrawContext2D = currentContext();
	resolveScopes();
	const scopes: Readonly<Span<float32>> = l.scopeValues[0..l.scopeTotal * SCOPE_FLOATS];
	let area: int32 = 0;
	for (let i: int32 = 0; i < commandCount(); i++) {
		if (commandField(i, CMD_VERTEX_COUNT) <= 0.0 && commandField(i, CMD_INSTANCE_COUNT) <= 0.0) {
			continue;
		}
		const cmd: Readonly<Span<float32>> = l.commands[i * COMMAND_FLOATS..(i + 1) * COMMAND_FLOATS];
		const r: ScissorRect = scissorRectOf(cmd, scopes, scopeAt(cmd, l.scopeTotal, l.scopeTotal > 0),
			1.0, fbW, fbH);
		area += (r.x1 - r.x0) * (r.y1 - r.y0);
	}
	return area;
}

function boxAt(x0: float32, y0: float32, x1: float32, y1: float32, rounding: float32): boolean {
	const tl: Vec2 = vec2(x0, y0);
	const tr: Vec2 = vec2(x1, y0);
	const bl: Vec2 = vec2(x0, y1);
	return pushRoundedClip(tl, tr, vec2(x1, y1), bl,
		roundClipOf(tl, tr, bl, x1 - x0, y1 - y0, CornerRadii.uniform(rounding)));
}

function nestedClipArea(scoped: boolean, outer: float32[4], inner: float32[4], rounding: float32): int32 {
	begin2d(64.0, 64.0, 1.0);
	if (scoped) {
		enterScope(0, vec2(0.0, 0.0), vec2(64.0, 0.0), vec2(64.0, 64.0), vec2(0.0, 64.0), 0.0, 0.0);
	}
	boxAt(outer[0], outer[1], outer[2], outer[3], rounding);
	boxAt(inner[0], inner[1], inner[2], inner[3], rounding);
	drawRect(vec2(0.0, 0.0), vec2(64.0, 64.0), rgba(1.0, 1.0, 1.0, 1.0), BlendMode.Alpha);
	popClip();
	popClip();
	if (scoped) { leaveScope(); }
	finishRecording();
	const area: int32 = scissoredDrawArea(64.0, 64.0);
	frameEnd();
	return area;
}

test "T1 a draw under nested Masks that meet replays inside their overlap" {
	for (const scoped of [false, true]) {
		assert nestedClipArea(scoped, [0.0, 0.0, 30.0, 30.0], [10.0, 10.0, 40.0, 40.0], 0.0) == 400;
	}
}

test "T1 a draw under nested Masks that do not meet replays no pixel" {
	for (const scoped of [false, true]) {
		const area: int32 = nestedClipArea(scoped, [0.0, 0.0, 20.0, 20.0], [40.0, 40.0, 60.0, 60.0], 0.0);
		console.log(`disjoint Masks, scoped ${scoped}: ${area} px scissored`);
		assert area == 0;
	}
}

test "T1 a draw under nested rounded Masks that cross at a corner replays no pixel" {
	for (const scoped of [false, true]) {
		const area: int32 = nestedClipArea(scoped, [0.0, 0.0, 40.0, 40.0], [20.0, 20.0, 60.0, 60.0], 10.0);
		console.log(`crossing rounded Masks, scoped ${scoped}: ${area} px scissored`);
		assert area == 0;
	}
}

function pushDiagonalStrip(cx: float32, cy: float32, length: float32, width: float32): void {
	const half: float32 = 0.70710678;
	const ex: float32 = half * length;
	const fx: float32 = half * width;
	const tl: Vec2 = vec2(cx - 0.5 * ex + 0.5 * fx, cy - 0.5 * ex - 0.5 * fx);
	const tr: Vec2 = vec2(tl.x + ex, tl.y + ex);
	const bl: Vec2 = vec2(tl.x - fx, tl.y + fx);
	pushClip(tl, tr, vec2(tr.x - fx, tr.y + fx), bl);
}

function parallelStripsArea(scoped: boolean, apart: float32): int32 {
	begin2d(64.0, 64.0, 1.0);
	if (scoped) {
		enterScope(0, vec2(0.0, 0.0), vec2(64.0, 0.0), vec2(64.0, 64.0), vec2(0.0, 64.0), 0.0, 0.0);
	}
	pushDiagonalStrip(32.0, 32.0, 60.0, 4.0);
	pushDiagonalStrip(32.0 - apart * 0.70710678, 32.0 + apart * 0.70710678, 60.0, 4.0);
	drawRect(vec2(0.0, 0.0), vec2(64.0, 64.0), rgba(1.0, 1.0, 1.0, 1.0), BlendMode.Alpha);
	popClip();
	popClip();
	if (scoped) { leaveScope(); }
	finishRecording();
	const area: int32 = scissoredDrawArea(64.0, 64.0);
	frameEnd();
	return area;
}

test "T1 a draw under nested rotated Masks on one axis that do not meet replays no pixel" {
	for (const scoped of [false, true]) {
		assert parallelStripsArea(scoped, 2.0) > 0;
		const area: int32 = parallelStripsArea(scoped, 20.0);
		console.log(`parallel rotated Masks 20 apart, scoped ${scoped}: ${area} px scissored`);
		assert area == 0;
	}
}

test "T1 a Mask left of the viewport keeps its clip, so what it reaches on screen is cut" {
	record(leftMaskScene(), 256.0, 150.0, 1.0);
	assert uiInstanceCount() == 1;
	const width: float32 = clipWidthOfInstance(0);
	console.log(`the left Mask's instance carries a clip ${width} wide`);
	assert width == 100.0;
}

function boxFillScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const plain = BoxStyle.create(CornerRadii.uniform(4.0), BorderWidths.uniform(1.0), rgba(1.0, 1.0, 1.0, 1.0));
	s.add(s.rect(40.0, 20.0, rgba(1.0, 1.0, 1.0, 1.0)).at(8.0, 8.0)).setBoxStyle(plain
		.linearFill(90.0, rgba(1.0, 0.0, 0.0, 1.0), 0.1, rgba(0.0, 0.0, 1.0, 1.0), 0.9,
			GradientSpace.Oklab)
		.ditheredFill());
	s.add(s.rect(30.0, 20.0, rgba(1.0, 1.0, 1.0, 0.5)).at(60.0, 8.0)).setBoxStyle(plain
		.slashFill(rgba(0.0, 1.0, 0.0, 1.0), rgba(0.0, 0.0, 0.0, 0.0), 2.0, 3.0)
		.castShadow(rgba(0.0, 0.0, 0.0, 0.5), 2.0, 1.0, 2.0));
	s.add(s.rect(30.0, 20.0, rgba(1.0, 1.0, 1.0, 1.0)).at(8.0, 36.0)).setBoxStyle(plain
		.checkerFill(rgba(1.0, 1.0, 1.0, 1.0), rgba(0.5, 0.5, 0.5, 1.0), 4.0)
		.castInsetShadow(rgba(0.0, 0.0, 0.0, 0.6), 2.0));
	return s.refOf(s.root);
}

test "T1 a box fill rides the box lanes, and a filled box draws its shadow as its own instance" {
	record(boxFillScene(), 128.0, 64.0, 1.0);
	assert uiInstanceCount() == 6;
	assert uiInstanceField(0, WORD_UI_PARAMS0) == 0.0;
	assert uiInstanceField(0, WORD_UI_PARAMS0 + 2) == 1.0;
	assert uiInstanceField(0, WORD_UI_PARAMS0 + 3) == 3.0;
	assert uiInstanceField(0, WORD_UI_PARAMS1) == 90.0;
	assert approx(uiInstanceField(0, WORD_UI_PARAMS1 + 1), 0.1);
	assert approx(uiInstanceField(0, WORD_UI_PARAMS1 + 2), 0.9);
	assert uiInstanceChannel(0, WORD_UI_COLOR_FILL, 0) == 255;
	assert uiInstanceChannel(0, WORD_UI_COLOR_EXTRA, 2) == 255;

	assert uiInstanceField(1, WORD_UI_PARAMS0) == 1.0;
	assert uiInstanceField(1, WORD_UI_ORIGIN_SIZE + 2) > 30.0;
	assert uiInstanceField(1, WORD_UI_BORDERS) == 15.0;
	assert uiInstanceField(1, WORD_UI_BORDERS + 1) == 10.0;
	assert uiInstanceChannel(1, WORD_UI_COLOR_EXTRA, 3) == 128;
	assert uiInstanceField(2, WORD_UI_PARAMS0) == 0.0;
	assert uiInstanceField(2, WORD_UI_PARAMS0 + 2) == 2.0;
	assert uiInstanceField(2, WORD_UI_ORIGIN_SIZE) == 60.0;
	assert uiInstanceField(2, WORD_UI_ORIGIN_SIZE + 2) == 30.0;
	assert uiInstanceChannel(2, WORD_UI_COLOR_FILL, 3) == 255;

	assert uiInstanceField(3, WORD_UI_PARAMS0) == 0.0;
	assert uiInstanceField(3, WORD_UI_PARAMS0 + 2) == 3.0;
	assert uiInstanceField(3, WORD_UI_PARAMS1) == 4.0;
	assert uiInstanceChannel(3, WORD_UI_COLOR_BORDER, 3) == 0;
	assert uiInstanceField(4, WORD_UI_PARAMS0) == 1.0;
	assert uiInstanceField(4, WORD_UI_BORDERS + 3) == 1.0;
	assert uiInstanceField(5, WORD_UI_PARAMS0) == 0.0;
	assert uiInstanceField(5, WORD_UI_PARAMS0 + 2) == 0.0;
	assert uiInstanceChannel(5, WORD_UI_COLOR_FILL, 3) == 0;
	assert uiInstanceChannel(5, WORD_UI_COLOR_BORDER, 3) == 255;
}

function borderLane(borders: BorderWidths, alpha: float32, dashes: boolean): float32 {
	const style = BoxStyle.create(CornerRadii.uniform(4.0), borders, rgba(1.0, 1.0, 1.0, alpha));
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const box = s.add(s.rect(20.0, 24.0, rgba(1.0, 1.0, 1.0, 1.0)).at(30.0, 20.0));
	box.setAlpha(0.5);
	box.setBoxStyle(dashes ? style.dashed() : style);
	record(s.refOf(s.root), 64.0, 64.0, 1.0);
	return uiInstanceField(0, WORD_UI_PARAMS0 + 1);
}

test "T1 a box's border lane is what its colour lets through, whatever the node's alpha" {
	assert borderLane(BorderWidths.uniform(1.0), 1.0, false) == 0.0;
	assert borderLane(BorderWidths.uniform(1.0), 0.25, false) == 0.75;
	assert borderLane(BorderWidths.uniform(1.0), 1.0, true) == 2.0;
	assert borderLane(BorderWidths.uniform(1.0), 0.25, true) == 2.75;
	assert borderLane(BorderWidths.uniform(0.0), 0.0, false) == 0.0;
}

test "T1 an inset shadow under a translucent border draws between a whole fill and the border" {
	const glass = BoxStyle.create(CornerRadii.uniform(4.0), BorderWidths.uniform(1.0), rgba(1.0, 1.0, 1.0, 0.25));
	record(oneBox(glass.castInsetShadow(rgba(0.0, 0.0, 0.0, 0.5), 2.0)), 128.0, 64.0, 1.0);
	assert uiInstanceCount() == 3;
	assert uiInstanceField(0, WORD_UI_PARAMS0 + 1) == 1.0;
	assert uiInstanceChannel(0, WORD_UI_COLOR_BORDER, 3) == 0;
	assert uiInstanceField(1, WORD_UI_PARAMS0) == 1.0;
	assert uiInstanceChannel(2, WORD_UI_COLOR_BORDER, 3) == 64;
	const solid = BoxStyle.create(CornerRadii.uniform(4.0), BorderWidths.uniform(1.0), rgba(1.0, 1.0, 1.0, 1.0));
	record(oneBox(solid.castInsetShadow(rgba(0.0, 0.0, 0.0, 0.5), 2.0)), 128.0, 64.0, 1.0);
	assert uiInstanceCount() == 1;
}

test "T1 a view painted only by a box fill draws the fill, not its transparent background" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const view = s.add(s.group().at(4.0, 4.0));
	view.setSize(40.0, 20.0);
	view.setBoxStyle(BoxStyle.create(CornerRadii.uniform(4.0), BorderWidths.uniform(0.0), rgba(0.0, 0.0, 0.0, 0.0))
		.linearFill(90.0, rgba(1.0, 0.5, 0.0, 1.0), 0.0, rgba(0.0, 0.5, 1.0, 1.0), 1.0,
			GradientSpace.Srgb));
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert uiInstanceCount() == 1;
	assert uiInstanceChannel(0, WORD_UI_COLOR_FILL, 3) == 255;
	assert uiInstanceChannel(0, WORD_UI_COLOR_EXTRA, 3) == 255;
}

function oneBox(style: BoxStyle): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(20.0, 24.0, rgba(1.0, 1.0, 1.0, 1.0)).at(30.0, 20.0)).setBoxStyle(style);
	return s.refOf(s.root);
}

test "T1 a drop shadow's negative spread stops at the box's smaller half-extent" {
	const shadows: BoxShadow[] = [
		{ color: rgba(0.0, 0.0, 0.0, 0.5), blur: 2.0, offsetX: 0.0, offsetY: 0.0, spread: -12.0,
			inset: false },
	];
	record(oneBox(BoxStyle.create(CornerRadii.uniform(2.0), BorderWidths.uniform(0.0), rgba(0.0, 0.0, 0.0, 0.0))
		.castShadows(shadows)), 128.0, 64.0, 1.0);
	assert uiInstanceField(0, WORD_UI_PARAMS0) == 1.0;
	assert uiInstanceField(0, WORD_UI_PARAMS1 + 2) == -10.0;
}

test "T1 ditheredFill before the fill it dithers still dithers it" {
	const plain = BoxStyle.create(CornerRadii.uniform(2.0), BorderWidths.uniform(0.0), rgba(0.0, 0.0, 0.0, 0.0));
	record(oneBox(plain.ditheredFill().linearFill(90.0, rgba(1.0, 0.0, 0.0, 1.0), 0.0,
		rgba(0.0, 0.0, 1.0, 1.0), 1.0, GradientSpace.Srgb)), 128.0, 64.0, 1.0);
	assert uiInstanceField(0, WORD_UI_PARAMS0 + 3) == 2.0;
}

test "T1 an inset shadow over a border of no width draws no border instance" {
	record(oneBox(BoxStyle.create(CornerRadii.uniform(2.0), BorderWidths.uniform(0.0), rgba(1.0, 0.0, 0.0, 1.0))
		.castShadows([
			{ color: rgba(0.0, 0.0, 0.0, 0.5), blur: 2.0, offsetX: 0.0, offsetY: 0.0, spread: 1.0,
				inset: true },
		])), 128.0, 64.0, 1.0);
	assert uiInstanceCount() == 2;
}

function shadowListScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const shadows: BoxShadow[] = [
		{ color: rgba(0.0, 0.0, 0.0, 0.3), blur: 1.0, offsetX: 0.0, offsetY: 2.0, spread: 1.0,
			inset: false },
		{ color: rgba(0.0, 0.0, 0.0, 0.2), blur: 4.0, offsetX: 0.0, offsetY: 6.0, spread: -2.0,
			inset: false },
		{ color: rgba(1.0, 1.0, 1.0, 0.0), blur: 2.0, offsetX: 0.0, offsetY: 0.0, spread: 0.0,
			inset: false },
		{ color: rgba(1.0, 1.0, 1.0, 0.4), blur: 1.0, offsetX: 0.0, offsetY: 1.0, spread: 0.5,
			inset: true },
	];
	s.add(s.rect(40.0, 24.0, rgba(0.2, 0.3, 0.4, 1.0)).at(40.0, 20.0)).setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(6.0), BorderWidths.uniform(0.0), rgba(0.0, 0.0, 0.0, 0.0),
	).castShadows(shadows));
	return s.refOf(s.root);
}

test "T1 a shadow list draws its drops in order, then the box, then its insets, with spread" {
	record(shadowListScene(), 128.0, 64.0, 1.0);
	assert uiInstanceCount() == 4;
	assert uiInstanceField(0, WORD_UI_PARAMS0) == 1.0;
	assert uiInstanceField(0, WORD_UI_PARAMS1 + 2) == 1.0;
	assert uiInstanceField(1, WORD_UI_PARAMS0) == 1.0;
	assert uiInstanceField(1, WORD_UI_PARAMS1 + 2) == -2.0;
	assert uiInstanceField(0, WORD_UI_BORDERS) == 20.0;
	assert uiInstanceField(0, WORD_UI_BORDERS + 1) == 12.0;
	const margin: float32 = 3.0 * 4.0 + 6.0;
	assert uiInstanceField(0, WORD_UI_ORIGIN_SIZE + 3) == 24.0 + 2.0 * margin;
	assert uiInstanceField(2, WORD_UI_PARAMS0) == 0.0;
	assert uiInstanceField(2, WORD_UI_ORIGIN_SIZE + 1) == 20.0;
	assert uiInstanceField(2, WORD_UI_ORIGIN_SIZE + 3) == 24.0;
	assert uiInstanceField(3, WORD_UI_PARAMS0) == 1.0;
	assert uiInstanceField(3, WORD_UI_BORDERS + 3) == 1.0;
	assert uiInstanceField(3, WORD_UI_PARAMS1 + 1) == 1.0;
	assert uiInstanceField(3, WORD_UI_PARAMS1 + 2) == 0.5;
}

test "T1 snapshot: dashed box style reaches the per-corner and per-side instance lanes" {
	assert snapshot("boxStyle", record(boxStyleScene(), 128.0, 64.0, 1.0));
}

test "T1 snapshot: a card and its label are one UI run of mixed modes" {
	assert snapshot("glyphs", record(glyphScene(), 128.0, 64.0, 1.0));
}

test "T1 snapshot: a fractional box records device-integral edges and snapped strokes" {
	assert snapshot("snap", record(snapScene(), 128.0, 64.0, 1.25));
}

test "T1 shadow inflation preserves the snapped visible box" {
	// A fractional margin must not move the reconstructed fill edge off-grid.
	const dpi: float32 = 1.25;
	assert snapshot("boxShadow", record(boxShadowScene(), 128.0, 64.0, dpi));
	const affineX: float32 = uiInstanceField(0, WORD_UI_AFFINE);
	const originX: float32 = uiInstanceField(0, WORD_UI_ORIGIN_SIZE);
	const quadWidth: float32 = uiInstanceField(0, WORD_UI_ORIGIN_SIZE + 2);
	const offsetX: float32 = uiInstanceField(0, WORD_UI_PARAMS1);
	const sigma: float32 = uiInstanceField(0, WORD_UI_PARAMS1 + 2);
	const margin: float32 = 3.0 * sigma + offsetX;
	const visibleLeft: float32 = (originX + margin * affineX) * dpi;
	const visibleRight: float32 = (originX + (quadWidth - margin) * affineX) * dpi;
	assert approx(visibleLeft, Math.round(visibleLeft) as float32);
	assert approx(visibleRight, Math.round(visibleRight) as float32);
}

test "T1 an offscreen box still emits when its shadow reaches the viewport" {
	record(shadowOnlyVisibleScene(), 100.0, 50.0, 1.0);
	assert uiInstanceCount() == 1;
}

const FRINGE_COLOR: float32 = 0.8;

function antialiasedRect(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const g = s.add(s.graphics());
	g.fillRect(0.0, 0.0, 10.0, 6.0, rgba(1.0, 1.0, 1.0, FRINGE_COLOR));
	g.setRotation(0.5).setScaleX(2.0).setScaleY(0.75).setPosition(40.0, 30.0);
	return g;
}

function outwardReach(p: Vec2, corners: Vec2[]): float32 {
	let area: float32 = 0.0;
	const m: int32 = corners.length as int32;
	for (let i: int32 = 0; i < m; i++) {
		const j: int32 = (i + 1) % m;
		area = area + corners[i].x * corners[j].y - corners[j].x * corners[i].y;
	}
	const outward: float32 = area > 0.0 ? -1.0 : 1.0;
	let reach: float32 = -1e30;
	for (let i: int32 = 0; i < m; i++) {
		const j: int32 = (i + 1) % m;
		const dx: float32 = corners[j].x - corners[i].x;
		const dy: float32 = corners[j].y - corners[i].y;
		const len: float32 = Math.sqrt((dx * dx + dy * dy) as float64) as float32;
		const nx: float32 = -dy / len * outward;
		const ny: float32 = dx / len * outward;
		const d: float32 = (p.x - corners[i].x) * nx + (p.y - corners[i].y) * ny;
		if (d > reach) { reach = d; }
	}
	return reach;
}

test "T1 an antialiased fill's fringe is one device pixel under rotation, shear and DPI" {
	const dpi: float32 = 1.5;
	const g = antialiasedRect();
	const root = g.scene.refOf(g.scene.root);
	record(root, 128.0, 96.0, dpi);
	const world = g.scene.worlds[g.id.index];
	const corners: Vec2[] = [
		vec2(0.0, 0.0) * world, vec2(10.0, 0.0) * world,
		vec2(10.0, 6.0) * world, vec2(0.0, 6.0) * world,
	];
	assert vertexCount() == 30;
	for (let i: int32 = 0; i < vertexCount(); i++) {
		const p = vec2(vertexField(i, 0), vertexField(i, 1));
		const device: float32 = outwardReach(p, corners) * dpi;
		if (vertexField(i, 7) == 0.0) {
			assert approx(device, 0.5);
		} else {
			assert approx(vertexField(i, 7), FRINGE_COLOR);
			assert approx(device, -0.5);
		}
	}
}

function peakCoverage(): float32 {
	let peak: float32 = 0.0;
	for (let i: int32 = 0; i < vertexCount(); i++) {
		if (vertexField(i, 7) > peak) { peak = vertexField(i, 7); }
	}
	return peak;
}

function recordFill(build: (g: NodeRef) => void, sx: float32, sy: float32): void {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const g = s.add(s.graphics().at(4.0, 4.0));
	g.setScaleX(sx);
	g.setScaleY(sy);
	build(g);
	record(s.refOf(s.root), 64.0, 64.0, 1.0);
}

test "T1 a fill thin only after a non-uniform scale collapses at its device thickness" {
	recordFill((g: NodeRef): void => {
		g.fillRect(0.0, 0.0, 10.0, 20.0, rgba(1.0, 1.0, 1.0, 1.0));
	}, 1.0, 0.01);
	assert approx(peakCoverage(), 0.2);
}

test "T1 a triangle wider than a device pixel keeps full coverage" {
	recordFill((g: NodeRef): void => {
		g.fillTriangle(vec2(0.0, 0.0), vec2(4.0, 0.0), vec2(0.0, 3.0), rgba(1.0, 1.0, 1.0, 1.0));
	}, 1.0, 1.0);
	assert approx(peakCoverage(), 1.0);
	recordFill((g: NodeRef): void => {
		g.fillTriangle(vec2(0.0, 0.0), vec2(4.0, 0.0), vec2(0.0, 3.0), rgba(1.0, 1.0, 1.0, 1.0));
	}, 0.8, 0.8);
	assert approx(peakCoverage(), 1.0);
}

test "T1 a rect of no width draws no ink" {
	recordFill((g: NodeRef): void => {
		g.fillRect(0.0, 0.0, 0.0, 20.0, rgba(1.0, 1.0, 1.0, 1.0));
	}, 1.0, 1.0);
	assert peakCoverage() == 0.0;
}

test "T1 a hairline stroke keeps its coverage instead of its inset" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const g = s.add(s.graphics());
	g.strokeLine(vec2(0.0, 10.0), vec2(20.0, 10.0), 0.5, rgba(1.0, 1.0, 1.0, 1.0));
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	let inner: int32 = 0;
	for (let i: int32 = 0; i < vertexCount(); i++) {
		const y: float32 = vertexField(i, 1);
		if (vertexField(i, 7) == 0.0) {
			assert approx(y, 10.0) || approx(y, 9.0) || approx(y, 11.0);
		} else {
			assert approx(y, 10.0);
			assert approx(vertexField(i, 7), 0.5);
			inner = inner + 1;
		}
	}
	assert inner > 0;
}

test "T1 a textured fill's uv follows its moved edge vertices" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const g = s.add(s.graphics());
	const t = tile(fakeTexture(7), 64.0, 64.0).sub(16.0, 16.0, 32.0, 32.0);
	g.fillTexRect(t, 0.0, 0.0, 32.0, 32.0, rgba(1.0, 1.0, 1.0, 1.0));
	record(s.refOf(s.root), 64.0, 64.0, 2.0);
	assert vertexCount() == 30;
	for (let i: int32 = 0; i < vertexCount(); i++) {
		assert approx(vertexField(i, 2), 0.25 + vertexField(i, 0) / 64.0);
		assert approx(vertexField(i, 3), 0.25 + vertexField(i, 1) / 64.0);
	}
}

test "T1 a fill whose fringe alone reaches the viewport still emits" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const g = s.add(s.graphics());
	g.fillRect(0.0, 0.0, 10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)).setPosition(-10.25, 0.0);
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert vertexCount() == 30;
}

test "T1 a Graphics with antialias off draws its body and nothing else" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const g = s.add(s.graphics());
	g.setAntialias(false).fillRect(0.0, 0.0, 10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0));
	g.setPosition(-10.25, 0.0);
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert vertexCount() == 0;
	g.setPosition(2.0, 0.0);
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert vertexCount() == 6;
}

function gradientBars(last: Color): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const bars: NodeRef = s.add(s.group());
	for (let k: int32 = 0; k < 3; k++) {
		bars.addChild(s.graphics().at((k as float32) * 20.0, 0.0).fillGradientRectStops(
			0.0, 0.0, 16.0, 8.0, rgba(1.0, 0.0, 0.0, 1.0), rgba(0.0, 1.0, 0.0, 1.0),
			k == 2 ? last : rgba(0.0, 0.0, 1.0, 1.0), 0.35, 0.0, GradientSpace.Srgb));
	}
	return bars;
}

test "a filled rectangle and a tinted picture store each corner once" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.graphics().setAntialias(false).fillRect(4.0, 4.0, 20.0, 10.0, rgba(1.0, 0.0, 0.0, 1.0)));
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert vertexCount() == 6 && pointCount() == 4;
	s.add(s.sprite(whiteTile(8.0, 8.0)).at(30.0, 4.0)).setColorAdd(rgba(0.1, 0.0, 0.0, 0.0));
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert vertexCount() == 12 && pointCount() == 8;
}

test "shapes under one gradient draw as one command, and another gradient starts its own" {
	record(gradientBars(rgba(0.0, 0.0, 1.0, 1.0)), 128.0, 64.0, 1.0);
	assert drawCommandCount() == 1 && effectCount() == 1;
	record(gradientBars(rgba(1.0, 1.0, 1.0, 1.0)), 128.0, 64.0, 1.0);
	assert drawCommandCount() == 2 && effectCount() == 2;
}

test "T1 snapshot: gradients and patterns keep draw order and effect records" {
	assert snapshot("gradients", record(gradientScene(), 128.0, 64.0, 1.0));
}
function uiEffects(): int32 {
	let effected: int32 = 0;
	for (let i: int32 = 0; i < commandCount(); i++) {
		if ((commandField(i, CMD_PIPELINE) as int32) != (Pipeline.Ui as int32)) { continue; }
		if (commandField(i, CMD_EFFECT) == (NO_EFFECT as float32)) { return -1; }
		effected = effected + 1;
	}
	return effected;
}

test "a box style beside a colour effect draws through the UI program with the effect" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const box = s.add(s.rect(40.0, 20.0, rgba(0.9, 0.7, 0.5, 1.0)).at(4.0, 4.0));
	box.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(6.0), BorderWidths.uniform(2.0), rgba(0.2, 0.3, 0.4, 1.0),
	));
	box.setColorMatrix(colorMatrixGrayscale(1.0));
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert uiInstanceCount() == 1;
	assert uiEffects() == 1;
}

function outlined(fill: Color, style: BoxStyle, blend: BlendMode): int32 {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(200.0, 160.0, fill).at(10.0, 10.0)).setBoxStyle(style).setBlend(blend);
	record(s.refOf(s.root), 240.0, 200.0, 1.0);
	return uiInstanceCount();
}

test "a large box with a border and no fill draws the strips its border is in" {
	const clear = rgba(0.0, 0.0, 0.0, 0.0);
	const red = rgba(1.0, 0.0, 0.0, 0.5);
	const edge = BoxStyle.create(CornerRadii.uniform(8.0), BorderWidths.uniform(1.0), red);
	assert outlined(clear, edge, BlendMode.Alpha) == 4;
	assert uiInstanceField(2, WORD_UI_CLIP_RECT + 2) < 30.0 && uiInstanceField(3, WORD_UI_CLIP_RECT) > 190.0;
	assert outlined(clear, edge.dashed(), BlendMode.Alpha) == 4;
	assert outlined(red, edge, BlendMode.Alpha) == 1;
	assert outlined(clear, edge, BlendMode.Multiply) == 1;
	assert outlined(clear, edge.castShadow(red, 3.0, 2.0, 1.0), BlendMode.Alpha) == 1;
}

test "a styled box that shows neither fill, border nor shadow records nothing" {
	const clear = rgba(0.0, 0.0, 0.0, 0.0);
	const red = rgba(1.0, 0.0, 0.0, 1.0);
	const round = BoxStyle.create(CornerRadii.uniform(8.0), BorderWidths.uniform(0.0), red);
	assert outlined(clear, round, BlendMode.Alpha) == 0;
	assert outlined(clear, BoxStyle.create(CornerRadii.uniform(8.0), BorderWidths.uniform(1.0), clear), BlendMode.Alpha) == 0;
	assert outlined(clear, round, BlendMode.None) == 1;
	assert outlined(red, round, BlendMode.Alpha) == 1;
	assert outlined(clear, round.castShadow(red, 3.0, 2.0, 1.0), BlendMode.Alpha) == 1;
	assert outlined(clear, round.checkerFill(red, clear, 4.0), BlendMode.Alpha) == 1;
}

const ADD_LANE: int32 = 16;
const KEY_LANE: int32 = 20;

function firstUiEffect(): int32 {
	for (let i: int32 = 0; i < commandCount(); i++) {
		if ((commandField(i, CMD_PIPELINE) as int32) == (Pipeline.Ui as int32)) {
			return commandField(i, CMD_EFFECT) as int32;
		}
	}
	return NO_EFFECT;
}

function lanesEqual(row: int32, add: Color, key: Color): boolean {
	if (row == NO_EFFECT) { return false; }
	return effectField(row, ADD_LANE) == add.r
		&& effectField(row, ADD_LANE + 1) == add.g
		&& effectField(row, ADD_LANE + 2) == add.b
		&& effectField(row, ADD_LANE + 3) == add.a
		&& effectField(row, KEY_LANE) == key.r
		&& effectField(row, KEY_LANE + 1) == key.g
		&& effectField(row, KEY_LANE + 2) == key.b
		&& effectField(row, KEY_LANE + 3) == key.a;
}

function styledBoxScene(style: BoxStyle, add: Color): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const box = s.add(s.rect(40.0, 20.0, rgba(0.9, 0.7, 0.5, 1.0)).at(4.0, 4.0));
	box.setBoxStyle(style);
	box.setColorAdd(add);
	return s.refOf(s.root);
}

const NONE: Color = rgba(0.0, 0.0, 0.0, 0.0);

test "a box style carries colorAdd into the effect row of its UI instance" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const box = s.add(s.rect(40.0, 20.0, rgba(0.9, 0.7, 0.5, 1.0)).at(4.0, 4.0));
	box.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(6.0), BorderWidths.uniform(2.0), rgba(0.2, 0.3, 0.4, 1.0),
	));
	box.setColorAdd(rgba(0.25, 0.5, 0.125, 0.0625));
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert uiInstanceCount() == 1;
	assert uiEffects() == 1;
	assert lanesEqual(firstUiEffect(), rgba(0.25, 0.5, 0.125, 0.0625), NONE);
}

test "a box style carries colorKey into the effect row of its UI instance" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const box = s.add(s.rect(40.0, 20.0, rgba(0.9, 0.7, 0.5, 1.0)).at(4.0, 4.0));
	box.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(6.0), BorderWidths.uniform(2.0), rgba(0.2, 0.3, 0.4, 1.0),
	));
	box.setColorKey(rgba(0.75, 0.5, 0.25, 1.0));
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert uiInstanceCount() == 1;
	assert uiEffects() == 1;
	assert lanesEqual(firstUiEffect(), NONE, rgba(0.75, 0.5, 0.25, 1.0));
}

test "a box style carries colorMatrix, colorAdd and colorKey together" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const box = s.add(s.rect(40.0, 20.0, rgba(0.9, 0.7, 0.5, 1.0)).at(4.0, 4.0));
	box.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(6.0), BorderWidths.uniform(2.0), rgba(0.2, 0.3, 0.4, 1.0),
	));
	box.setColorMatrix(colorMatrixGrayscale(1.0));
	box.setColorAdd(rgba(0.125, 0.0, 0.0, 0.0));
	box.setColorKey(rgba(1.0, 1.0, 1.0, 0.5));
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	assert uiInstanceCount() == 1;
	assert uiEffects() == 1;
	const row: int32 = firstUiEffect();
	assert lanesEqual(row, rgba(0.125, 0.0, 0.0, 0.0), rgba(1.0, 1.0, 1.0, 0.5));
	assert effectField(row, 0) == colorMatrixGrayscale(1.0).m11;
}

test "a shadowed box and a dashed box record one effected UI instance each" {
	const add = rgba(0.0625, 0.125, 0.0, 0.0);
	const shadowed = styledBoxScene(BoxStyle.create(
		CornerRadii.uniform(6.0), BorderWidths.uniform(2.0), rgba(0.2, 0.3, 0.4, 1.0),
	).castShadow(rgba(0.0, 0.0, 0.1, 0.5), 3.0, 2.0, 1.0), add);
	record(shadowed, 64.0, 32.0, 1.0);
	assert uiInstanceCount() == 1;
	assert uiEffects() == 1;
	assert lanesEqual(firstUiEffect(), add, NONE);
	const dashed = styledBoxScene(BoxStyle.create(
		CornerRadii.uniform(6.0), BorderWidths.uniform(2.0), rgba(0.2, 0.3, 0.4, 1.0),
	).dashed(), add);
	record(dashed, 64.0, 32.0, 1.0);
	assert uiInstanceCount() == 1;
	assert uiEffects() == 1;
	assert lanesEqual(firstUiEffect(), add, NONE);
}

test "an underline and a selection beside a colour effect draw with it" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const line = s.add(s.underline(72.0, 2.0, rgba(0.9, 0.3, 0.2, 1.0), false).at(8.0, 8.0));
	line.setColorAdd(rgba(0.1, 0.0, 0.0, 0.0));
	const band = s.add(s.selection(80.0, 18.0, rgba(0.2, 0.5, 0.9, 0.65),
		-6.0, 58.0, 12.0, 92.0).at(28.0, 30.0));
	band.setColorAdd(rgba(0.1, 0.0, 0.0, 0.0));
	record(s.refOf(s.root), 160.0, 64.0, 1.0);
	assert uiInstanceCount() == 2;
	assert uiEffects() >= 1;
}

test "an image style beside a colour effect draws through the UI program with the effect" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const image = s.add(s.sprite(tile(fakeTexture(17), 64.0, 64.0)).at(4.0, 4.0));
	image.setImageStyle(imageStyle(CornerRadii.uniform(4.0), false, ObjectFit.Cover));
	image.setColorMatrix(colorMatrixGrayscale(1.0));
	record(s.refOf(s.root), 80.0, 80.0, 1.0);
	assert uiInstanceCount() == 1;
	assert uiEffects() == 1;
}

test "T1 snapshot: image style reaches UV, radii, grayscale, and image mode lanes" {
	assert snapshot("imageStyle", record(imageStyleScene(), 128.0, 108.0, 1.0));
}
test "an image style carries its tile's premultiplied bit into its instance" {
	record(premultipliedStyleScene(), 96.0, 40.0, 1.0);
	assert uiInstanceCount() == 2;
	assert uiInstanceField(0, WORD_UI_PARAMS1 + 1) == 0.0;
	assert uiInstanceField(1, WORD_UI_PARAMS1 + 1) == 1.0;
	assert uiInstanceField(1, WORD_UI_PARAMS1) == 1.0;
}
test "T1 snapshot: retained underline and selection nodes reach their UI modes" {
	assert snapshot("textPrimitives", record(textPrimitiveScene(), 160.0, 96.0, 1.0));
}

test "T1 a run's colour multiplies with its label's, as h2d's colour segments do" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const clear = rgba(0.0, 0.0, 0.0, 0.0);
	const runs: TextRun[] = [{
		len: 2, font: DEFAULT_FONT, color: rgba(1.0, 0.5, 0.25, 1.0), background: clear,
		underline: clear, strikethrough: clear,
	}];
	s.add(s.label("Hi", 12.0, rgba(0.5, 1.0, 1.0, 0.5)).setTextRuns(runs).at(4.0, 4.0));
	record(s.refOf(s.root), 64.0, 32.0, 1.0);
	let glyphs: int32 = 0;
	for (let i: int32 = 0; i < uiInstanceCount(); i++) {
		if (uiInstanceChannel(i, WORD_UI_COLOR_FILL, 3) <= 0) { continue; }
		assert uiInstanceChannel(i, WORD_UI_COLOR_FILL, 0) == 128;
		assert uiInstanceChannel(i, WORD_UI_COLOR_FILL, 1) == 128;
		assert uiInstanceChannel(i, WORD_UI_COLOR_FILL, 2) == 64;
		assert uiInstanceChannel(i, WORD_UI_COLOR_FILL, 3) == 128;
		glyphs = glyphs + 1;
	}
	assert glyphs == 2;
}


test "T1 a wavy run's wave takes the font's thickness at every scale, its stroke the snapped one" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const clear = rgba(0.0, 0.0, 0.0, 0.0);
	const runs: TextRun[] = [{
		len: 5, font: DEFAULT_FONT, color: rgba(1.0, 1.0, 1.0, 1.0), background: clear,
		underline: rgba(1.0, 0.0, 0.0, 1.0), underlineStyle: UnderlineStyle.Wavy, strikethrough: clear,
	}];
	s.add(s.label("error", 16.0, rgba(1.0, 1.0, 1.0, 1.0)).setTextRuns(runs).at(4.0, 4.0));
	const thickness: float32 = decorationMetrics(fontFace(DEFAULT_FONT), 16.0).underlineThickness;
	for (const scale of [1.0, 1.25, 1.5]) {
		record(s.refOf(s.root), 96.0, 32.0, scale as float32);
		let waves: int32 = 0;
		for (let i: int32 = 0; i < uiInstanceCount(); i++) {
			if (uiInstanceField(i, WORD_UI_PARAMS0) != (InstanceMode.Underline as int32) as float32) { continue; }
			waves = waves + 1;
			assert approx(uiInstanceField(i, WORD_UI_BORDERS + 3), thickness);
			assert approx(uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 3), thickness * 3.0);
			assert approx(uiInstanceField(i, WORD_UI_BORDERS) * scale as float32,
				Math.round(uiInstanceField(i, WORD_UI_BORDERS) * scale as float32) as float32);
		}
		assert waves == 1;
	}
}

test "recording an unchanged tree twice is byte-identical" {
	// The precondition for persistent instance ranges in P5. Without it, "a node that did not
	// change has byte-identical instance data" is a hope rather than a property.
	const root = orderScene();
	const first: string = record(root, 128.0, 64.0, 1.0);
	const second: string = record(root, 128.0, 64.0, 1.0);
	assert first.equals(second);
}

test "the walk records and uploads nothing" {
	// The negative only this tier can assert. A frame that has been recorded but not replayed
	// has commands and vertices and has touched no buffer: the one upload per frame happens in
	// the replay, which T1 never calls.
	const before: int32 = uploadCount();
	const text: string = record(breaksScene(), 128.0, 64.0, 1.0);
	assert (text.length as int32) > 0;
	assert commandCount() > 0;
	// Geometry landed in one stream or the other. Asserting `vertexCount() > 0` alone
	// stopped being true the moment sprites became instances, and an assertion that a
	// refactor can silently satisfy by emitting nothing is worse than none.
	assert vertexCount() + spriteInstanceCount() + uiInstanceCount() > 0;
	assert uploadCount() == before;
}

test "the growth policy: max(2x, pow2), no shrink, and a drop past the cap" {
	const initial: int32 = 1 << 20;
	const cap: int32 = 192 << 20;
	// From nothing the first allocation is the initial size, however small the need.
	assert growthTarget(0, 1) == initial;
	assert growthTarget(0, initial) == initial;
	// A need inside what is already held changes nothing - no shrink, ever.
	assert growthTarget(initial, 1) == initial;
	assert growthTarget(initial, initial) == initial;
	// One byte past the boundary doubles.
	assert growthTarget(initial, initial + 1) == initial * 2;
	// And keeps doubling until it fits rather than growing to exactly what was asked for.
	assert growthTarget(initial, initial * 5) == initial * 8;
	// At the cap it stops at the cap.
	assert growthTarget(cap / 2, cap) == cap;
	// Past it, 0 - the caller's signal to drop the frame with an error instead of truncating
	// it silently, which is the defect this replaced (VOID2D.md P1).
	assert growthTarget(cap, cap + 1) == 0;
	assert growthTarget(0, cap + 1) == 0;
}

function recordedInstances(root: NodeRef, w: float32, h: float32): Vec<uint32> {
	setSceneSmooth(true);
	begin2d(w, h, 1.0);
	root.sync(identity2d(), true);
	root.draw(1.0, w, h);
	finishRecording();
	let out: Vec<uint32> = new Array(0);
	for (let i = 0; i < uiInstanceCount(); i++) {
		for (let w = 0; w < UI_WORDS; w++) { out.push(uiInstanceWord(i, w)); }
	}
	frameEnd();
	return out;
}

test "a caret blink changes no instance but the caret's" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("let x = 1;\nx + 2", 16.0, rgba(0.9, 0.9, 0.9, 1.0)).at(8.0, 6.0));
	text.setSelectionRange({ start: 4, length: 9 }, rgba(0.3, 0.5, 0.9, 0.5));
	text.setCursorIndex(13, rgba(1.0, 1.0, 1.0, 1.0));
	const shown = recordedInstances(s.refOf(s.root), 160.0, 64.0);
	s.tick(0.6);
	const hidden = recordedInstances(s.refOf(s.root), 160.0, 64.0);
	assert (shown.length as int32) == (hidden.length as int32);
	const caretFill: int32 = (hidden.length as int32) - UI_WORDS + WORD_UI_COLOR_FILL;
	let differing: int32 = 0;
	for (let i = 0; i < (hidden.length as int32); i++) {
		if (shown[i] != hidden[i] && i != caretFill) { differing = differing + 1; }
	}
	if (differing > 0) { console.log(`t1: ${differing} instance words moved on a blink`); }
	assert differing == 0;
	assert (shown[caretFill] >> 24) == 255;
	assert (hidden[caretFill] >> 24) == 0;
	s.tick(0.5);
	const back = recordedInstances(s.refOf(s.root), 160.0, 64.0);
	assert (back.length as int32) == (shown.length as int32);
	assert (back[caretFill] >> 24) == 255;
}

test "a ragged selection is one row quad per line, each carrying its neighbours" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("abcdef\nab\nabcdefgh", 16.0, rgba(0.9, 0.9, 0.9, 1.0)));
	text.setSelectionRange({ start: 2, length: 14 }, rgba(0.3, 0.5, 0.9, 0.5));
	setSceneSmooth(true);
	begin2d(200.0, 80.0, 1.0);
	s.refOf(s.root).sync(identity2d(), true);
	s.refOf(s.root).draw(1.0, 200.0, 80.0);
	finishRecording();
	let rows: int32 = 0;
	let firstRow: int32 = -1;
	for (let i = 0; i < uiInstanceCount(); i++) {
		if (uiInstanceField(i, WORD_UI_PARAMS0) == (InstanceMode.Selection as int32) as float32) {
			if (firstRow < 0) { firstRow = i; }
			rows = rows + 1;
		}
	}
	assert rows == 3;
	assert uiInstanceField(firstRow, WORD_UI_PARAMS1 + 1) == 0.0;
	assert uiInstanceField(firstRow, WORD_UI_PARAMS1 + 3) > 0.0;
	assert uiInstanceField(firstRow + 1, WORD_UI_PARAMS1 + 1) > 0.0;
	assert uiInstanceField(firstRow + 1, WORD_UI_PARAMS1 + 3) > 0.0;
	assert uiInstanceField(firstRow + 2, WORD_UI_PARAMS1 + 3) == 0.0;
	frameEnd();
}

function selectedSpans(root: NodeRef, w: float32, h: float32): Vec<float32> {
	setSceneSmooth(true);
	begin2d(w, h, 1.0);
	root.sync(identity2d(), true);
	root.draw(1.0, w, h);
	finishRecording();
	let spans: Vec<float32> = new Array(0);
	for (let i = 0; i < uiInstanceCount(); i++) {
		if (uiInstanceField(i, WORD_UI_PARAMS0) != (InstanceMode.Selection as int32) as float32) {
			continue;
		}
		const centre: float32 = uiInstanceField(i, WORD_UI_ORIGIN_SIZE) +
			uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 2) * 0.5;
		const half: float32 = uiInstanceField(i, WORD_UI_BORDERS);
		spans.push(centre - half);
		spans.push(centre + half);
	}
	frameEnd();
	return spans;
}

test "a highlight draws what a selection of its range and colour draws" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("abcdef\nab\nabcdefgh", 16.0, rgba(0.9, 0.9, 0.9, 1.0)));
	const color = rgba(0.3, 0.5, 0.9, 0.5);
	const bare = recordedInstances(s.refOf(s.root), 200.0, 80.0);
	text.setSelectionRange({ start: 2, length: 14 }, color);
	const selected = recordedInstances(s.refOf(s.root), 200.0, 80.0);
	text.setSelectionRange({ start: 0, length: 0 }, color);
	text.setHighlights([{ start: 2, length: 14, color: color }]);
	const lit = recordedInstances(s.refOf(s.root), 200.0, 80.0);
	assert (selected.length as int32) == (bare.length as int32) + 3 * UI_WORDS;
	assert (lit.length as int32) == (selected.length as int32);
	for (let i = 0; i < (lit.length as int32); i++) { assert lit[i] == selected[i]; }
	const none: TextHighlight[] = [];
	text.setHighlights(none);
	assert (recordedInstances(s.refOf(s.root), 200.0, 80.0).length as int32) == (bare.length as int32);
}

test "highlights lie in their order under the selection, each joined to its own rows alone" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("abcdef\nabcdef\nabcdef", 16.0, rgba(0.9, 0.9, 0.9, 1.0)));
	const found = rgba(1.0, 1.0, 0.0, 1.0);
	const peer = rgba(0.0, 1.0, 0.0, 1.0);
	const own = rgba(0.0, 0.0, 1.0, 1.0);
	text.setSelectionRange({ start: 8, length: 3 }, own);
	text.setHighlights([
		{ start: 0, length: 2, color: found }, { start: 9, length: 7, color: peer },
		{ start: 14, length: 2, color: found },
	]);
	setSceneSmooth(true);
	begin2d(200.0, 80.0, 1.0);
	s.refOf(s.root).sync(identity2d(), true);
	s.refOf(s.root).draw(1.0, 200.0, 80.0);
	finishRecording();
	let fills: Vec<uint32> = new Array(0);
	let joins: Vec<boolean> = new Array(0);
	for (let i = 0; i < uiInstanceCount(); i++) {
		if (uiInstanceField(i, WORD_UI_PARAMS0) != (InstanceMode.Selection as int32) as float32) {
			continue;
		}
		fills.push(uiInstanceWord(i, WORD_UI_COLOR_FILL));
		joins.push(uiInstanceField(i, WORD_UI_PARAMS1 + 1) > 0.0);
		joins.push(uiInstanceField(i, WORD_UI_PARAMS1 + 3) > 0.0);
	}
	frameEnd();
	assert (fills.length as int32) == 5;
	assert fills[1] == fills[2] && fills[0] == fills[3];
	assert fills[0] != fills[1] && fills[4] != fills[0] && fills[4] != fills[1];
	const joined: boolean[] = [false, false, false, true, true, false, false, false, false, false];
	for (let k = 0; k < 10; k++) { assert joins[k] == joined[k]; }
}

test "a selection across a wrap with no separator lights only the text it covers" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("well-known", 16.0, rgba(0.9, 0.9, 0.9, 1.0)));
	text.setMaxWidth(nodeWidth(text, "well-") + 1.0);
	const lines = text.textLayout().lines;
	assert (lines.length as int32) == 2;
	assert lines[0].indexEnd == 5 && lines[1].indexStart == 5;
	const color = rgba(0.3, 0.5, 0.9, 0.5);
	text.setSelectionRange({ start: 5, length: 5 }, color);
	const fromWrap = selectedSpans(s.refOf(s.root), 200.0, 80.0);
	assert (fromWrap.length as int32) == 2;
	assert approx(fromWrap[0], lines[1].x);
	text.setSelectionRange({ start: 2, length: 6 }, color);
	const acrossWrap = selectedSpans(s.refOf(s.root), 200.0, 80.0);
	assert (acrossWrap.length as int32) == 4;
	assert approx(acrossWrap[1], lines[0].x + lines[0].width);
}

test "a label's runs, selection and caret draw under a colour effect" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("ab\ncd", 16.0, rgba(0.9, 0.9, 0.9, 1.0)));
	text.setSelectionRange({ start: 1, length: 3 }, rgba(0.3, 0.5, 0.9, 0.5));
	text.setCursorIndex(4, rgba(1.0, 1.0, 1.0, 1.0));
	const plain = selectedSpans(s.refOf(s.root), 200.0, 80.0);
	assert (plain.length as int32) > 0;
	text.setColorMatrix(colorMatrixGrayscale(1.0));
	const spans = selectedSpans(s.refOf(s.root), 200.0, 80.0);
	assert (spans.length as int32) == (plain.length as int32);
	assert uiEffects() >= 1;
}

test "a selected row covers its trailing spaces, and a blank indented row its indent" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("ab  \n    \ncd", 16.0, rgba(0.9, 0.9, 0.9, 1.0)));
	text.setSelectionRange({ start: 0, length: 11 }, rgba(0.3, 0.5, 0.9, 0.5));
	text.setCursorIndex(4, rgba(1.0, 1.0, 1.0, 1.0));
	const spans = selectedSpans(s.refOf(s.root), 200.0, 80.0);
	const l = text.textLayout();
	const spaces = l.glyphs[3];
	const indent = l.glyphs[l.lines[1].firstGlyph + 3];
	assert (spans.length as int32) == 6;
	assert spans[1] > spaces.x + spaces.advance;
	assert spans[3] > indent.x + indent.advance;
}

test "selected rows meet across line spacing, half of it above each row and half below" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("ab\ncd\nef", 16.0, rgba(0.9, 0.9, 0.9, 1.0)));
	text.setLineSpacing(6.0);
	text.setSelectionRange({ start: 0, length: 8 }, rgba(0.3, 0.5, 0.9, 0.5));
	setSceneSmooth(true);
	begin2d(200.0, 100.0, 1.0);
	s.refOf(s.root).sync(identity2d(), true);
	s.refOf(s.root).draw(1.0, 200.0, 100.0);
	finishRecording();
	let tops: Vec<float32> = new Array(0);
	let bottoms: Vec<float32> = new Array(0);
	for (let i = 0; i < uiInstanceCount(); i++) {
		if (uiInstanceField(i, WORD_UI_PARAMS0) != (InstanceMode.Selection as int32) as float32) {
			continue;
		}
		const top: float32 = uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 1);
		const bottom: float32 = top + uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 3);
		tops.push(top);
		bottoms.push(bottom);
	}
	frameEnd();
	const lines = text.textLayout().lines;
	assert (tops.length as int32) == 3;
	assert approx(bottoms[0], tops[1]) && approx(bottoms[1], tops[2]);
	assert approx(tops[0], lines[0].top - 3.0);
}

test "under setForceWidth a selected row that ends in a mark reaches its last cell" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("aé", 16.0, rgba(0.9, 0.9, 0.9, 1.0)));
	text.setForceWidth(10.0);
	text.setSelectionRange({ start: 0, length: 3 }, rgba(0.3, 0.5, 0.9, 0.5));
	const spans = selectedSpans(s.refOf(s.root), 200.0, 80.0);
	assert (spans.length as int32) == 2;
	assert approx(spans[1], 20.0);
}

test "text query bounds exclude the editing margin while its visible selection still records" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const text = s.add(s.label("ab", 16.0, rgba(0.9, 0.9, 0.9, 1.0)));
	text.setX(-text.textWidth() - 4.0);
	text.setSelectionRange({ start: 0, length: 2 }, rgba(0.3, 0.5, 0.9, 0.5));
	begin2d(200.0, 80.0, 1.0);
	s.refOf(s.root).sync(identity2d(), true);
	let bounds = emptyBounds();
	text.getBounds(bounds);
	assert bounds.xMax < 0.0;
	s.refOf(s.root).draw(1.0, 200.0, 80.0);
	finishRecording();
	let selections: int32 = 0;
	for (let i = 0; i < uiInstanceCount(); i++) {
		if (uiInstanceField(i, WORD_UI_PARAMS0) != (InstanceMode.Selection as int32) as float32) {
			continue;
		}
		selections = selections + 1;
		const x: float32 = uiInstanceField(i, WORD_UI_ORIGIN_SIZE);
		const w: float32 = uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 2);
		assert x < 0.0 && x + w > 0.0;
	}
	assert selections == 1;
	frameEnd();
}

test "a premultiplied tile carries its bit into the command and splits the run" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const straight = s.sprite(tile(fakeTexture(11), 8.0, 8.0));
	straight.addChild(s.sprite(tile(fakeTexture(11), 8.0, 8.0).premultiplied()).at(8.0, 0.0));
	begin2d(16.0, 16.0, 1.0);
	straight.sync(identity2d(), true);
	straight.draw(1.0, 16.0, 16.0);
	finishRecording();
	assert commandCount() == 2;
	assert commandField(0, CMD_SAMPLER) < (SOURCE_PREMULTIPLIED as float32);
	assert commandField(1, CMD_SAMPLER) >= (SOURCE_PREMULTIPLIED as float32);
	assert commandField(1, CMD_BREAK) == (BreakReason.Sampler as int32) as float32;
	frameEnd();
}

when (voidSvg) {
	const ICON_SOURCE: string = `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" ` +
		`viewBox="0 0 24 24"><path d="M12 3 L21 20 L3 20 Z" fill="#000"/></svg>`;

	function iconSheet(): IconId {
		const r = registerIcon(ICON_SOURCE);
		if (!r.ok) {
			console.log(`icon refused: ${r.error.what}`);
			unreachable;
		}
		return r.value;
	}

	function iconScene(id: IconId): NodeRef {
		const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
		s.add(s.icon(id, 24.0, 24.0, rgba(1.0, 1.0, 1.0, 1.0)).at(8.0, 8.0));
		s.add(s.icon(id, 24.0, 24.0, rgba(0.9, 0.3, 0.2, 0.5)).at(40.0, 8.0));
		s.add(s.icon(id, 16.0, 16.0, rgba(0.2, 0.7, 0.4, 1.0)).at(72.0, 8.0));
		const turned = s.add(s.icon(id, 24.0, 24.0, rgba(0.3, 0.5, 0.9, 1.0)).at(100.0, 24.0));
		turned.setRotation(0.5);
		return s.refOf(s.root);
	}

	function iconTileOf(root: NodeRef, child: int32): int32 {
		return iconTile(root.scene.payloads[root.scene.children[root.id.index][child]]);
	}

	test "T1 snapshot: icons are Glyph-mode UI instances, a tint and a turn included" {
		assert snapshot("icon", record(iconScene(iconSheet()), 128.0, 64.0, 1.0));
	}

	function maskRunsScene(id: IconId): NodeRef {
		const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
		for (let row: int32 = 0; row < 4; row++) {
			const m = s.add(s.mask(120.0, 20.0).at(4.0, 4.0 + (row as float32) * 22.0));
			m.addChild(s.icon(id, 16.0, 16.0, rgba(0.62, 0.70, 0.82, 1.0)).at(2.0, 2.0));
			m.addChild(s.label(`row${row}.ms`, 13.0, rgba(0.86, 0.90, 0.98, 1.0)).at(22.0, 2.0));
		}
		return s.refOf(s.root);
	}

	test "T1 snapshot: rows of a rect Mask around an icon and a label" {
		assert snapshot("maskRuns", record(maskRunsScene(iconSheet()), 128.0, 96.0, 1.0));
	}

	test "icons of one id at one raster size hold one tile, a turned one at its mean scale too" {
		const root = iconScene(iconSheet());
		record(root, 128.0, 64.0, 1.0);
		const shared: int32 = iconTileOf(root, 0);
		assert shared >= 0;
		assert iconTileOf(root, 1) == shared;
		assert iconTileOf(root, 3) == shared;
		assert iconTileOf(root, 2) != shared;
		assert glyphAtlas.tile(shared).refs == 3;
		assert glyphAtlas.tile(shared).width == 48;
		assert glyphAtlas.tile(iconTileOf(root, 2)).width == 32;
	}

	test "an icon drawn at a DPI rasterizes at twice the device pixels it covers" {
		const root = iconScene(iconSheet());
		record(root, 192.0, 96.0, 1.5);
		assert glyphAtlas.tile(iconTileOf(root, 0)).width == 72;
		assert glyphAtlas.tile(iconTileOf(root, 2)).width == 48;
	}

	test "removing an icon gives its tile back and drawing it again takes one" {
		const root = iconScene(iconSheet());
		record(root, 128.0, 64.0, 1.0);
		const first: NodeRef = root.scene.refOf(root.scene.children[root.id.index][0]);
		const shared: int32 = iconTileOf(root, 0);
		assert glyphAtlas.tile(shared).refs == 3;
		root.removeChild(first);
		assert glyphAtlas.tile(shared).refs == 2;
		assert iconTile(first.scene.payloads[first.id.index]) == -1;
		root.addChild(first);
		record(root, 128.0, 64.0, 1.0);
		assert glyphAtlas.tile(shared).refs == 3;
	}

	test "resizing an icon keeps its tile until it settles, then takes the new size's and lets the old one go" {
		const root = iconScene(iconSheet());
		record(root, 128.0, 64.0, 1.0);
		const small: NodeRef = root.scene.refOf(root.scene.children[root.id.index][2]);
		const before: int32 = iconTileOf(root, 2);
		small.setSize(24.0, 24.0);
		for (let i: int32 = 0; i < PICTURE_SETTLED_FRAMES; i++) {
			record(root, 128.0, 64.0, 1.0);
			assert iconTileOf(root, 2) == before;
		}
		record(root, 128.0, 64.0, 1.0);
		assert iconTileOf(root, 2) == iconTileOf(root, 0);
		assert glyphAtlas.tile(before).refs == 0;
		assert glyphAtlas.tile(iconTileOf(root, 0)).refs == 4;
	}

	test "a refused icon mask is counted, reported once, retried and drawn once the atlas has room" {
		const id: IconId = iconSheet();
		const maxPages: int32 = glyphAtlas.maxPages;
		glyphAtlas.dispose();
		glyphAtlas.maxPages = 1;
		const side: int32 = glyphAtlas.pageSize - GLYPH_GUTTER;
		const holder = acquireIconMask(glyphAtlas, id, side, side);
		assert holder.ok;
		const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
		const blocked = s.add(s.icon(id, 24.0, 24.0, rgba(1.0, 1.0, 1.0, 1.0)));
		const refusals: int32 = iconRefusals();
		const reports: int32 = iconRefusalReports();
		const root: NodeRef = s.refOf(s.root);
		record(root, 128.0, 64.0, 1.0);
		assert iconRefusals() == refusals + 1;
		assert iconRefusalReports() == reports + 1;
		assert (s.retry.length as int32) == 1;
		assert iconTile(s.payloads[blocked.id.index]) == -1;
		s.retryRefused();
		assert (s.retry.length as int32) == 0;
		record(root, 128.0, 64.0, 1.0);
		assert iconRefusals() == refusals + 2;
		assert iconRefusalReports() == reports + 1;
		assert (s.retry.length as int32) == 1;
		s.retryRefused();
		glyphAtlas.release(holder.value);
		record(root, 128.0, 64.0, 1.0);
		assert (s.retry.length as int32) == 0;
		assert iconTile(s.payloads[blocked.id.index]) >= 0;
		assert iconRefusals() == refusals + 2;
		s.close();
		glyphAtlas.dispose();
		glyphAtlas.maxPages = maxPages;
	}

	test "a node that is not drawn holds its icon registration" {
		const id: IconId = iconSheet();
		const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
		assert iconHolds(id) == 0;
		s.add(s.icon(id, 8.0, 8.0, rgba(1.0, 1.0, 1.0, 1.0)));
		s.add(s.icon(id, 9.0, 9.0, rgba(1.0, 1.0, 1.0, 1.0)));
		assert iconHolds(id) == 2;
	}
}

when (voidProfiler) {
	function overlayStream(mode: OverlayMode, w: float32, h: float32, dpi: float32): string {
		profilerOverlayFeed(fixtureProfiler(), FIXTURE_BACKEND);
		profilerOverlaySetMode(mode);
		begin2d(w, h, dpi);
		profilerOverlayRecord(w, h, dpi);
		finishRecording();
		let out: string = "";
		for (const line of formatStream().split("\n")) {
			if (line.length == 0 || line.startsWith("u ")) { continue; }
			out = out + line + "\n";
		}
		for (let i: int32 = 0; i < uiInstanceCount(); i++) {
			out = out + `u ${i} mode ${uiInstanceField(i, WORD_UI_PARAMS0) as int32}`;
			out = out + ` at ${f2(uiInstanceField(i, WORD_UI_ORIGIN_SIZE))}`;
			out = out + ` ${f2(uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 1))}`;
			out = out + ` size ${f2(uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 2))}`;
			out = out + ` ${f2(uiInstanceField(i, WORD_UI_ORIGIN_SIZE + 3))}`;
			out = out + ` fill ${f2(unorm(i, WORD_UI_COLOR_FILL, 0))}`;
			out = out + ` ${f2(unorm(i, WORD_UI_COLOR_FILL, 1))}`;
			out = out + ` ${f2(unorm(i, WORD_UI_COLOR_FILL, 2))}`;
			out = out + ` ${f2(unorm(i, WORD_UI_COLOR_FILL, 3))}\n`;
		}
		frameEnd();
		return out;
	}

	test "T1 snapshot: the profiler overlay is one UI run of Box rects, panel first" {
		const full: string = overlayStream(OverlayMode.Full, 384.0, 280.0, 1.0);
		const minimal: string = overlayStream(OverlayMode.Minimal, 256.0, 144.0, 1.5);
		assert snapshot("profilerOverlay", `full\n${full}minimal\n${minimal}`);
	}

	test "a hidden overlay records no command and no instance" {
		const hidden: string = overlayStream(OverlayMode.Hidden, 384.0, 280.0, 1.0);
		assert hidden.startsWith("commands 0 draws 0 vertices 0 uiInstances 0");
	}
}

// A rounded Mask with a square one inside, then a rotated rounded Mask with four different corners.
function roundedClipScene(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const card = s.add(s.mask(40.0, 30.0).at(4.0, 4.0));
	card.setMaskRadii(CornerRadii.uniform(6.0));
	card.addChild(s.rect(60.0, 60.0, rgba(0.0, 1.0, 0.0, 1.0)).at(-10.0, -10.0));
	const inner = card.addChild(s.mask(20.0, 20.0).at(30.0, 5.0));
	inner.addChild(s.rect(30.0, 30.0, rgba(1.0, 0.0, 0.0, 1.0)));
	const turned = s.add(s.mask(30.0, 20.0).at(80.0, 20.0));
	turned.setPivot(15.0, 10.0);
	turned.setRotation(0.4);
	turned.setMaskRadii({ topLeft: 8.0, topRight: 0.0, bottomRight: 4.0, bottomLeft: 2.0 });
	turned.addChild(s.rect(50.0, 40.0, rgba(0.0, 0.0, 1.0, 1.0)).at(-10.0, -10.0));
	return s.refOf(s.root);
}

test "T1 snapshot: a rounded Mask carries its frame and corners beside the rect clips" {
	assert snapshot("roundedClip", record(roundedClipScene(), 128.0, 64.0, 1.0));
}

function firstDraw(): int32 {
	for (let i: int32 = 0; i < commandCount(); i++) {
		if (commandField(i, CMD_INSTANCE_COUNT) > 0.0) { return i; }
	}
	return -1;
}

function roundPoint(i: int32, p: Vec2): Vec2 {
	return vec2(
		p.x * commandField(i, CMD_CLIP_ROUND_U) + p.y * commandField(i, CMD_CLIP_ROUND_U + 1)
			- commandField(i, CMD_CLIP_ROUND_U + 2),
		p.x * commandField(i, CMD_CLIP_ROUND_V) + p.y * commandField(i, CMD_CLIP_ROUND_V + 1)
			- commandField(i, CMD_CLIP_ROUND_V + 2));
}

// The parent's scale under the Mask's rotation is a shear, and a negative one a reflection: the
// frame must still put every local point at its offset from the centre, scaled as the box's SDF is.
function roundFrameMatchesLocal(sx: float32): boolean {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const parent = s.add(s.group().at(150.0, 40.0));
	parent.setScaleX(sx);
	const mask = parent.addChild(s.mask(40.0, 20.0));
	mask.setRotation(0.4);
	mask.setMaskRadii(CornerRadii.uniform(5.0));
	mask.addChild(s.rect(80.0, 40.0, rgba(0.0, 1.0, 0.0, 1.0)).at(-20.0, -10.0));
	record(s.refOf(s.root), 320.0, 160.0, 1.0);
	const world = trs2d(150.0, 40.0, 0.0, sx, 1.0) * trs2d(0.0, 0.0, 0.4, 1.0, 1.0);
	const o: Vec2 = vec2(0.0, 0.0) * world;
	const ex: Vec2 = vec2(1.0, 0.0) * world;
	const ey: Vec2 = vec2(0.0, 1.0) * world;
	const xLength: float64 =
		Math.sqrt(((ex.x - o.x) * (ex.x - o.x) + (ex.y - o.y) * (ex.y - o.y)) as float64);
	const yLength: float64 =
		Math.sqrt(((ey.x - o.x) * (ey.x - o.x) + (ey.y - o.y) * (ey.y - o.y)) as float64);
	const g: float32 = Math.sqrt(xLength * yLength) as float32;
	const i: int32 = firstDraw();
	let ok: boolean = i >= 0 && approx(commandField(i, CMD_CLIP_RADII), 5.0 * g)
		&& approx(commandField(i, CMD_CLIP_ROUND_U + 3), 20.0 * g)
		&& approx(commandField(i, CMD_CLIP_ROUND_V + 3), 10.0 * g);
	const local = [vec2(0.0, 0.0), vec2(40.0, 0.0), vec2(40.0, 20.0), vec2(0.0, 20.0),
		vec2(20.0, 10.0), vec2(7.0, 13.0)];
	for (const p of local) {
		const at: Vec2 = roundPoint(i, p * world);
		ok = ok && approx(at.x, (p.x - 20.0) * g) && approx(at.y, (p.y - 10.0) * g);
	}
	return ok;
}

test "T1 a rounded Mask's frame is exact under a stretched, sheared or reflected parent" {
	assert roundFrameMatchesLocal(1.0);
	assert roundFrameMatchesLocal(2.0);
	assert roundFrameMatchesLocal(0.5);
	assert roundFrameMatchesLocal(-2.0);
}

test "T1 a square Mask records no round shape, so its fragments skip the corner test" {
	record(clipScene(), 128.0, 64.0, 1.0);
	for (let i: int32 = 0; i < commandCount(); i++) {
		for (let f: int32 = 0; f < 12; f++) { assert commandField(i, CMD_CLIP_ROUND_U + f) == 0.0; }
	}
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const m = s.add(s.mask(24.0, 16.0).at(10.0, 4.0));
	m.setMaskRadii(CornerRadii.uniform(3.0));
	m.setMaskRadii(CornerRadii.uniform(0.0));
	m.addChild(s.rect(40.0, 40.0, rgba(0.0, 1.0, 0.0, 1.0)));
	record(s.refOf(s.root), 128.0, 64.0, 1.0);
	assert uiInstanceCount() == 1;
	for (let i: int32 = 0; i < commandCount(); i++) { assert !roundedAt(i); }
}

function nestedRoundScene(
	ow: float32, oh: float32, outerRadius: float32, ix: float32, iy: float32, iw: float32,
	ih: float32, innerRadius: float32,
): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const outer = s.add(s.mask(ow, oh).at(20.0, 20.0));
	outer.setMaskRadii(CornerRadii.uniform(outerRadius));
	const inner = outer.addChild(s.mask(iw, ih).at(ix, iy));
	inner.setMaskRadii(CornerRadii.uniform(innerRadius));
	inner.addChild(s.rect(200.0, 200.0, rgba(0.0, 1.0, 0.0, 1.0)).at(-100.0, -100.0));
	return s.refOf(s.root);
}

function drawnRadius(): float32 {
	const i: int32 = firstDraw();
	return i < 0 ? -1.0 : commandField(i, CMD_CLIP_RADII);
}

test "T1 nested rounded Masks clip to the one inside the other, or draw nothing and say so" {
	record(nestedRoundScene(40.0, 30.0, 6.0, 10.0, 5.0, 20.0, 20.0, 4.0), 128.0, 96.0, 1.0);
	assert drawnRadius() == 4.0;
	assert commandField(firstDraw(), CMD_CLIP_ROUND_U + 3) == 10.0;
	record(nestedRoundScene(40.0, 30.0, 6.0, 0.0, 0.0, 40.0, 30.0, 6.0), 128.0, 96.0, 1.0);
	assert drawnRadius() == 6.0;
	record(nestedRoundScene(20.0, 20.0, 4.0, -20.0, -20.0, 60.0, 60.0, 8.0), 128.0, 96.0, 1.0);
	assert drawnRadius() == 4.0;
	assert commandField(firstDraw(), CMD_CLIP_ROUND_U + 3) == 10.0;
	record(nestedRoundScene(40.0, 30.0, 10.0, 20.0, 0.0, 40.0, 30.0, 10.0), 128.0, 96.0, 1.0);
	assert uiInstanceCount() == 0;
}

test "T1 a rounded Mask scrolls through the world matrices, as a rotated one does" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const outer = s.add(s.mask(60.0, 40.0));
	const list = outer.addChild(s.mask(60.0, 40.0));
	list.scrollTo(0.0, 10.0);
	assert s.scrollScope(list.liveRow("test"));
	outer.setMaskRadii(CornerRadii.uniform(6.0));
	assert !s.scrollScope(list.liveRow("test"));
	list.setMaskRadii(CornerRadii.uniform(6.0));
	assert !s.scrollScope(list.liveRow("test"));
	assert list.scroll().y == 10.0 && list.scroll().radii.topLeft == 6.0;
}
