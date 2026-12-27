import { NO_SCOPE, SCOPE_DEEP } from "./commandFields";
import { CommandKind, DrawCommand, RoundClip } from "./displayList";
import { CoveringBox, ScissorRect, scissorRectOf, scopeAt } from "./coverage";
import { LEAST_SAVED_PIXELS, RAMP, boxInterior, overlap } from "./boxInterior";
import {
	UI_WORDS, WORD_UI_AFFINE, WORD_UI_BORDERS, WORD_UI_CLIP_RECT, WORD_UI_ORIGIN_SIZE,
	WORD_UI_UV_RADII,
} from "./instanceLayout";
import { EDGE_SLACK, FrameSize, lane, opaqueBox, plainRun, rounded } from "./openingFill";
import { Bounds2D } from "./types";
import { fmax } from "./fillTessellator/geometry";

// As many as Chromium keeps (renderer_settings.h:47 @6b40ebe7b0f6). A frame of the Alloium editor
// has ten worth it, and the topmost eight hide 3.30 of the 3.33 windows all ten do.
export const MOST_COVERING_BOXES: int32 = 10;
// How far a clip's axis may lean from upright over a whole frame and stay inside the ramp.
const UPRIGHT_SLACK: float32 = 1.0e-4;

struct RunView {
	seen: Bounds2D;
	round: RoundClip;
	shiftX: float32;
	shiftY: float32;
	dpi: float32;
}

function large(b: Bounds2D): boolean {
	const w: float32 = b.xMax - b.xMin;
	const h: float32 = b.yMax - b.yMin;
	return w > 0.0 && h > 0.0 && w * h >= LEAST_SAVED_PIXELS;
}

function mayCover(ui: Readonly<Span<uint32>>, i: int32, dpi: float32): boolean {
	const at: int32 = i * UI_WORDS;
	if (!opaqueBox(ui, at)) { return false; }
	const w: float32 = lane(ui, at + WORD_UI_ORIGIN_SIZE + 2) * lane(ui, at + WORD_UI_AFFINE) * dpi;
	const h: float32 =
		lane(ui, at + WORD_UI_ORIGIN_SIZE + 3) * lane(ui, at + WORD_UI_AFFINE + 3) * dpi;
	return large({ xMin: 0.0, yMin: 0.0, xMax: w, yMax: h });
}

function insertBox(ref boxes: Vec<int32>, i: int32): void {
	let at: int32 = boxes.length as int32;
	while (at > 0 && boxes[at - 1] > i) { at--; }
	if (at > 0 && boxes[at - 1] == i) { return; }
	boxes.push(i);
	for (let k: int32 = (boxes.length as int32) - 1; k > at; k--) { boxes[k] = boxes[k - 1]; }
	boxes[at] = i;
}

function scanBoxes(
	ref boxes: Vec<int32>, ui: Readonly<Span<uint32>>, from: int32, to: int32, dpi: float32,
): void {
	for (let i: int32 = from; i < to; i++) {
		if (mayCover(ui, i, dpi)) { insertBox(boxes, i); }
	}
}

function inRanges(i: int32, ranges: Readonly<Span<int32>>, rangeCount: int32): boolean {
	for (let r: int32 = 0; r < rangeCount; r++) {
		if (i >= ranges[r * 2] && i < ranges[r * 2 + 1]) { return true; }
	}
	return false;
}

// Keeps `boxes` the ascending instances of a list that could cover something, reading only the
// ranges that changed; a negative count reads them all.
export function refreshBoxes(
	ref boxes: Vec<int32>, ui: Readonly<Span<uint32>>, uiCount: int32,
	ranges: Readonly<Span<int32>>, rangeCount: int32, dpi: float32,
): void {
	const tests: int64 = (boxes.length as int64) * (rangeCount as int64);
	if (rangeCount < 0 || tests > (uiCount as int64)) {
		boxes.length = 0;
		scanBoxes(boxes, ui, 0, uiCount, dpi);
		return;
	}
	let kept: int32 = 0;
	for (let k: int32 = 0; k < (boxes.length as int32); k++) {
		const i: int32 = boxes[k];
		if (i >= uiCount || inRanges(i, ranges, rangeCount)) { continue; }
		boxes[kept] = i;
		kept++;
	}
	boxes.length = kept;
	for (let r: int32 = 0; r < rangeCount; r++) {
		scanBoxes(boxes, ui, ranges[r * 2], Math.min(ranges[r * 2 + 1], uiCount), dpi);
	}
}

function leans(axis: float32, other: float32): boolean {
	return Math.abs(axis - 1.0) > UPRIGHT_SLACK || Math.abs(other) > UPRIGHT_SLACK;
}

function inset(b: Bounds2D, x: float32, y: float32): Bounds2D {
	return { xMin: b.xMin + x, yMin: b.yMin + y, xMax: b.xMax - x, yMax: b.yMax - y };
}

function area(b: Bounds2D): float32 {
	return fmax(b.xMax - b.xMin, 0.0) * fmax(b.yMax - b.yMin, 0.0);
}

// The larger part of `rect` clear of a rounded clip's corners: between them or beside them.
function insideRound(rect: Bounds2D, run: RunView): Bounds2D | null {
	const r: RoundClip = run.round;
	if (!rounded(r)) { return rect; }
	if (leans(r.ux, r.uy) || leans(r.vy, r.vx)) { return null; }
	const corner: float32 = RAMP + run.dpi * fmax(
		fmax(r.topLeft, r.topRight), fmax(r.bottomRight, r.bottomLeft),
	);
	const clip: Bounds2D = {
		xMin: (r.uOffset - r.uHalf + run.shiftX) * run.dpi,
		yMin: (r.vOffset - r.vHalf + run.shiftY) * run.dpi,
		xMax: (r.uOffset + r.uHalf + run.shiftX) * run.dpi,
		yMax: (r.vOffset + r.vHalf + run.shiftY) * run.dpi,
	};
	const between: Bounds2D = overlap(rect, inset(clip, corner, RAMP));
	const beside: Bounds2D = overlap(rect, inset(clip, RAMP, corner));
	return area(between) > area(beside) ? between : beside;
}

function insideOf(ui: Readonly<Span<uint32>>, i: int32, run: RunView): ScissorRect | null {
	const at: int32 = i * UI_WORDS;
	const box: int32 = at + WORD_UI_ORIGIN_SIZE;
	const radii: int32 = at + WORD_UI_UV_RADII;
	const sides: int32 = at + WORD_UI_BORDERS;
	const clip: int32 = at + WORD_UI_CLIP_RECT;
	const sx: float32 = lane(ui, at + WORD_UI_AFFINE) * run.dpi;
	const sy: float32 = lane(ui, at + WORD_UI_AFFINE + 3) * run.dpi;
	const most: float32 = fmax(sx, sy);
	const x: float32 = (lane(ui, box) + run.shiftX) * run.dpi;
	const y: float32 = (lane(ui, box + 1) + run.shiftY) * run.dpi;
	const body = boxInterior(
		{ xMin: x, yMin: y, xMax: x + lane(ui, box + 2) * sx, yMax: y + lane(ui, box + 3) * sy },
		[
			lane(ui, radii) * most, lane(ui, radii + 1) * most, lane(ui, radii + 2) * most,
			lane(ui, radii + 3) * most,
		],
		[
			lane(ui, sides) * sx, lane(ui, sides + 1) * sy, lane(ui, sides + 2) * sx,
			lane(ui, sides + 3) * sy,
		],
	);
	if (body == null) { return null; }
	const cut: Bounds2D = overlap(overlap(body, run.seen), {
		xMin: (lane(ui, clip) + run.shiftX) * run.dpi,
		yMin: (lane(ui, clip + 1) + run.shiftY) * run.dpi,
		xMax: (lane(ui, clip + 2) + run.shiftX) * run.dpi,
		yMax: (lane(ui, clip + 3) + run.shiftY) * run.dpi,
	});
	const seen = insideRound(cut, run);
	if (seen == null) { return null; }
	const whole: Bounds2D = {
		xMin: Math.ceil((seen.xMin - EDGE_SLACK) as float64) as float32,
		yMin: Math.ceil((seen.yMin - EDGE_SLACK) as float64) as float32,
		xMax: Math.floor((seen.xMax + EDGE_SLACK) as float64) as float32,
		yMax: Math.floor((seen.yMax + EDGE_SLACK) as float64) as float32,
	};
	if (!large(whole)) { return null; }
	return {
		x0: whole.xMin as int32, y0: whole.yMin as int32, x1: whole.xMax as int32,
		y1: whole.yMax as int32,
	};
}

function boxesBefore(boxes: Readonly<Span<int32>>, instance: int32): int32 {
	let low: int32 = 0;
	let high: int32 = boxes.length as int32;
	while (low < high) {
		const middle: int32 = low + (high - low) / 2;
		if (boxes[middle] < instance) { low = middle + 1; } else { high = middle; }
	}
	return low;
}

function standsDeep(
	commands: Readonly<Span<DrawCommand>>, commandCount: int32, scopes: Readonly<Span<float32>>,
	scopeCount: int32,
): boolean {
	let last: int32 = NO_SCOPE;
	for (let c: int32 = 0; c < commandCount; c++) {
		if (commands[c].scope == last || commands[c].kind != CommandKind.Draw) { continue; }
		last = commands[c].scope;
		const scope: int32 = scopeAt(commands[c], scopeCount, scopes.length > 0);
		if (scope >= 0 && scopes[scope + SCOPE_DEEP] != 0.0) { return true; }
	}
	return false;
}

// The topmost boxes of a recorded screen list that hide what lies under them, topmost first. The
// first `opening` instances are the clear colour already. None where a node stands at a depth of
// its own, because the depth buffer is then the nodes'.
export function coveringBoxes(
	ref found: Vec<CoveringBox>, boxes: Readonly<Span<int32>>,
	commands: Readonly<Span<DrawCommand>>, commandCount: int32, scopes: Readonly<Span<float32>>,
	scopeCount: int32, ui: Readonly<Span<uint32>>, size: FrameSize, opening: int32,
): void {
	found.length = 0;
	if (boxes.length == 0 || standsDeep(commands, commandCount, scopes, scopeCount)) { return; }
	for (let c: int32 = commandCount - 1; c >= 0; c--) {
		const cmd: DrawCommand = commands[c];
		if (!plainRun(cmd)) { continue; }
		const from: int32 = c == 0 ? cmd.first + opening : cmd.first;
		let k: int32 = boxesBefore(boxes, cmd.first + cmd.count);
		if (k == 0 || boxes[k - 1] < from) { continue; }
		const scope: int32 = scopeAt(cmd, scopeCount, scopes.length > 0);
		const rect: ScissorRect = scissorRectOf(
			cmd, scopes, scope, size.dpi, (size.width as float32) / size.dpi,
			(size.height as float32) / size.dpi,
		);
		const run: RunView = {
			seen: {
				xMin: rect.x0 as float32, yMin: rect.y0 as float32, xMax: rect.x1 as float32,
				yMax: rect.y1 as float32,
			},
			round: cmd.clip.round,
			shiftX: scope >= 0 ? scopes[scope] : 0.0,
			shiftY: scope >= 0 ? scopes[scope + 1] : 0.0,
			dpi: size.dpi,
		};
		for (; k > 0 && boxes[k - 1] >= from; k--) {
			const inside = insideOf(ui, boxes[k - 1], run);
			if (inside == null) { continue; }
			found.push({ command: c, instance: boxes[k - 1], inside: inside });
			if ((found.length as int32) == MOST_COVERING_BOXES) { return; }
		}
	}
}
