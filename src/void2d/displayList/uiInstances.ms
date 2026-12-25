import { Bounds2D, Color, Transform2D } from "../types";
import { overlap } from "../boxInterior";
import { InstanceMode, UiInstance, packChannel } from "../instance";
import { floatBits } from "../floatBits";
import { copyWords } from "../wordCopy";
import { scissorMin, scissorMax } from "../coverage";
import { WORD_UI_COLOR_FILL, UI_WORDS } from "../instanceLayout";
import { Clip } from "./records";
import { activeContext } from "./context";
import { growWords, reserveWords } from "./grow";
import { addDirtyUi } from "./patch";
import { stop } from "../stop";

// Few more than the list holds are left to its own growth, a half at a time, so many small labels
// do not copy it once each.
export function roomForUiInstances(count: int32): boolean {
	return count * 2 < activeContext.uiInstanceTotal ||
		(activeContext.uiInstanceTotal + count) * UI_WORDS <=
			(activeContext.uiInstances.length as int32);
}

export function reserveUiInstances(count: int32): void {
	reserveWords(activeContext.uiInstances, (activeContext.uiInstanceTotal + count) * UI_WORDS);
}

function uiSlot(): int32 {
	if (!activeContext.limited || activeContext.uiInstanceTotal < activeContext.limit.uiInstances) {
		return activeContext.uiInstanceTotal;
	}
	const at: int32 = activeContext.spill.uiInstances;
	activeContext.spill = { ...activeContext.spill, uiInstances: at + 1 };
	return at;
}

export const NO_INSTANCE_CLIP: float32 = 1.0e9;

// The scissor's rect as x0 y0 x1 y1, snapped outward to device pixels as scissorRectOf snaps it;
// a scope's shift is whole device pixels, so snapping before it lands on the same edges.
function clipLane(): Bounds2D {
	const c: Clip = activeContext.clip;
	if (c.w < 0.0 || c.h < 0.0) { return { xMin: 0.0, yMin: 0.0, xMax: 0.0, yMax: 0.0 }; }
	if (c.w <= 0.0 || c.h <= 0.0) {
		const far: float32 = NO_INSTANCE_CLIP;
		return { xMin: -far, yMin: -far, xMax: far, yMax: far };
	}
	const s: float32 = activeContext.renderTargetScale != 0.0
		? activeContext.renderTargetScale
		: activeContext.frameDpi;
	return {
		xMin: (scissorMin(c.x, s) as float32) / s, yMin: (scissorMin(c.y, s) as float32) / s,
		xMax: (scissorMax(c.x + c.w, s) as float32) / s,
		yMax: (scissorMax(c.y + c.h, s) as float32) / s,
	};
}

function packColor(c: Color): uint32 {
	return (packChannel(c.r) as uint32) |
		((packChannel(c.g) as uint32) << 8) |
		((packChannel(c.b) as uint32) << 16) |
		((packChannel(c.a) as uint32) << 24);
}

// Append one UI instance as the words the GPU reads: float lanes by their bits and colours
// packed to UBYTE4N here, once, instead of on every upload.
export function pushUiInstance(inst: UiInstance, originX: float32, originY: float32): void {
	pushClippedUi(inst, originX, originY, clipLane());
}

// The instance cut to `part`, a rect in the same units as its origin.
export function pushUiInstancePart(
	inst: UiInstance, part: Bounds2D, originX: float32, originY: float32,
): void {
	pushClippedUi(inst, originX, originY, overlap(clipLane(), {
		xMin: part.xMin - originX, yMin: part.yMin - originY,
		xMax: part.xMax - originX, yMax: part.yMax - originY,
	}));
}

function pushClippedUi(
	inst: UiInstance, originX: float32, originY: float32, clip: Bounds2D,
): void {
	const [u0, u1, u2, u3] = inst.uvRadii;
	const [bl, bt, br, bb] = inst.borders;
	const [p1, p2, p3] = inst.params;
	const [q0, q1, q2, q3] = inst.params1;
	const a: Transform2D = inst.affine;
	pushUiWords([
		floatBits(a.a), floatBits(a.b), floatBits(a.c), floatBits(a.d),
		floatBits(inst.x - originX), floatBits(inst.y - originY),
		floatBits(inst.w), floatBits(inst.h),
		floatBits(u0), floatBits(u1), floatBits(u2), floatBits(u3),
		floatBits(bl), floatBits(bt), floatBits(br), floatBits(bb),
		floatBits((inst.mode as int32) as float32), floatBits(p1), floatBits(p2), floatBits(p3),
		floatBits(q0), floatBits(q1), floatBits(q2), floatBits(q3),
		floatBits(clip.xMin), floatBits(clip.yMin), floatBits(clip.xMax), floatBits(clip.yMax),
		packColor(inst.fill), packColor(inst.border), packColor(inst.extra),
	]);
}

export function pushGlyphInstance(
	mode: InstanceMode,
	flag: float32,
	image: float32,
	affine: Transform2D,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	u0: float32,
	v0: float32,
	u1: float32,
	v1: float32,
	fill: Color,
	originX: float32,
	originY: float32,
): void {
	const clip: Bounds2D = clipLane();
	pushUiWords([
		floatBits(affine.a), floatBits(affine.b), floatBits(affine.c), floatBits(affine.d),
		floatBits(x - originX), floatBits(y - originY), floatBits(w), floatBits(h),
		floatBits(u0), floatBits(v0), floatBits(u1), floatBits(v1),
		0, 0, 0, 0,
		floatBits((mode as int32) as float32), floatBits(flag), 0, 0,
		0, floatBits(image), 0, 0,
		floatBits(clip.xMin), floatBits(clip.yMin), floatBits(clip.xMax), floatBits(clip.yMax),
		packColor(fill), 0, 0,
	]);
}

// The words in instanceLayout.ms's order, WORD_UI_AFFINE to WORD_UI_COLOR_EXTRA.
function pushUiWords(record: uint32[31]): void {
	const base: int32 = uiSlot() * UI_WORDS;
	growWords(activeContext.uiInstances, base + UI_WORDS);
	copyWords(activeContext.uiInstances, base, record, 0, UI_WORDS);
	activeContext.uiInstanceTotal = activeContext.uiInstanceTotal + 1;
}

export function recolourUiInstance(index: int32, fill: Color): void {
	if (index < 0 || index >= activeContext.uiInstanceTotal) {
		stop(`recolour of UI record ${index} outside the ${activeContext.uiInstanceTotal} written`);
	}
	const at: int32 = index * UI_WORDS + WORD_UI_COLOR_FILL;
	const packed: uint32 = packColor(fill);
	if (activeContext.uiInstances[at] == packed) { return; }
	activeContext.uiInstances[at] = packed;
	addDirtyUi(index, index + 1);
}
