// Draws the pixels of one triangle, or of a quad drawn as two. A rectangle is halved until the shader's `area` function says
// that its colour changes along one axis or none; then one row, one column or one pixel is shaded
// for all of it.
import { GPUColorTargetState, GPUCpuStage } from "../types.ms";
import { BOTH_AXES, AXIS_X, AXIS_Y, NOTHING, TEXELS, askArea } from "../../shader/printCpu/range";
import { blendTexel } from "./blend";
import { DepthTest, held, passes, putDepth } from "./depth";
import { Edge, Run, cut, reaches } from "./edges";
import { textures } from "./texture";

// A rectangle this small costs less to shade than to ask about.
const FEW_PIXELS = 16;
// What of the held colour a clear pixel keeps, in 16.16.
const ALL: uint32 = 65536;
const LANES = 5;

export struct Shape {
	varyings: int32;
	x: float32;
	y: float32;
	// Whether every corner has w 1, so a varying changes evenly over the screen.
	flat: boolean;
	share: float32;
	shareX: float32;
	shareY: float32;
	// The depth at x, y and its change to the next pixel right and down.
	depth: float32;
	depthX: float32;
	depthY: float32;
	edges: Edge[4];
}

// Where a draw writes, and with what. No colour is written where slot is -1.
export struct Ink {
	slot: int32;
	level: int32;
	first: int32;
	width: int32;
	blueFirst: boolean;
	fragment: (stage: GPUCpuStage) => boolean;
	area: ((stage: GPUCpuStage) => int32) | null;
	state: GPUColorTargetState;
	// Whether isPlainOver holds for `state`.
	plain: boolean;
	depth: DepthTest;
}

// Each varying at the shape's first corner, and its change to the next pixel right and down.
export const starts: float32[] = [];
export const stepsX: float32[] = [];
export const stepsY: float32[] = [];
// The varyings that differ between two pixels of the shape.
let moving: int32[] = [];
// Shaded pixels: four channels in the target's order and what they keep of the held ones, 16.16.
const row: uint32[] = [];

function setPixel(stage: GPUCpuStage, shape: Shape, x: int32, y: int32): void {
	const dx: float32 = (x as float32) + 0.5 - shape.x;
	const dy: float32 = (y as float32) + 0.5 - shape.y;
	stage.pixelX = (x as float32) + 0.5;
	stage.pixelY = (y as float32) + 0.5;
	for (const k of moving) {
		stage.varyings[k] = starts[k] + dx * stepsX[k] + dy * stepsY[k];
	}
	if (shape.flat) {
		return;
	}
	// The varyings are held over w: this gives their own values and slopes.
	stage.pixelShare = shape.share + dx * shape.shareX + dy * shape.shareY;
	const w: float32 = 1.0 / stage.pixelShare;
	for (const k of moving) {
		const value: float32 = stage.varyings[k] * w;
		stage.varyings[k] = value;
		stage.slopesX[k] = (stepsX[k] - value * shape.shareX) * w;
		stage.slopesY[k] = (stepsY[k] - value * shape.shareY) * w;
	}
}

function setArea(
	stage: GPUCpuStage,
	shape: Shape,
	x0: int32,
	y0: int32,
	x1: int32,
	y1: int32,
): void {
	const left: float32 = (x0 as float32) + 0.5 - shape.x;
	const right: float32 = ((x1 - 1) as float32) + 0.5 - shape.x;
	const top: float32 = (y0 as float32) + 0.5 - shape.y;
	const bottom: float32 = ((y1 - 1) as float32) + 0.5 - shape.y;
	stage.pixelX = (x0 as float32) + 0.5;
	stage.pixelY = (y0 as float32) + 0.5;
	stage.areaWidth = (x1 - x0 - 1) as float32;
	stage.areaHeight = (y1 - y0 - 1) as float32;
	for (const k of moving) {
		const a: float32 = left * stepsX[k];
		const b: float32 = right * stepsX[k];
		const c: float32 = top * stepsY[k];
		const d: float32 = bottom * stepsY[k];
		stage.lows[k] = starts[k] + (a < b ? a : b) + (c < d ? c : d);
		stage.highs[k] = starts[k] + (a < b ? b : a) + (c < d ? d : c);
		stage.axes[k] = (a != b ? AXIS_X : 0) | (c != d ? AXIS_Y : 0);
	}
}

function fixed(value: float32, one: float32): uint32 {
	return value > 0.0 ? ((value < 1.0 ? value : 1.0) * one + 0.5) as uint32 : 0;
}

function shade(stage: GPUCpuStage, shape: Shape, ink: Ink, x: int32, y: int32, to: int32): void {
	setPixel(stage, shape, x, y);
	const at = to * LANES;
	if (!ink.fragment(stage)) {
		for (let lane = 0; lane < 4; lane++) {
			row[at + lane] = 0;
		}
		row[at + 4] = ALL;
		return;
	}
	const one: float32 = 255.0 * 65536.0;
	row[at] = fixed(stage.color[ink.blueFirst ? 2 : 0], one);
	row[at + 1] = fixed(stage.color[1], one);
	row[at + 2] = fixed(stage.color[ink.blueFirst ? 0 : 2], one);
	row[at + 3] = fixed(stage.color[3], one);
	row[at + 4] = ALL - fixed(stage.color[3], 65536.0);
}

function over(source: uint32, held: uint8, keep: uint32): uint8 {
	return Math.min((source + (held as uint32) * keep + 32768) >> 16, 255) as uint8;
}

function blendRow(to: Span<uint8>, from: Readonly<Span<uint32>>, count: int32): void {
	for (let i = 0; i < count; i++) {
		const keep = from[i * LANES + 4];
		to[i * 4] = over(from[i * LANES], to[i * 4], keep);
		to[i * 4 + 1] = over(from[i * LANES + 1], to[i * 4 + 1], keep);
		to[i * 4 + 2] = over(from[i * LANES + 2], to[i * 4 + 2], keep);
		to[i * 4 + 3] = over(from[i * LANES + 3], to[i * 4 + 3], keep);
	}
}

function blendSame(to: Span<uint8>, from: Readonly<Span<uint32>>, count: int32): void {
	const red = from[0];
	const green = from[1];
	const blue = from[2];
	const alpha = from[3];
	const keep = from[4];
	for (let i = 0; i < count; i++) {
		to[i * 4] = over(red, to[i * 4], keep);
		to[i * 4 + 1] = over(green, to[i * 4 + 1], keep);
		to[i * 4 + 2] = over(blue, to[i * 4 + 2], keep);
		to[i * 4 + 3] = over(alpha, to[i * 4 + 3], keep);
	}
}

function runOf(shape: Shape, x0: int32, x1: int32, y: int32): Run {
	let run: Run = { from: x0, to: x1 };
	for (let e = 0; e < 4; e++) {
		run = shape.edges[e].cut(run, y);
	}
	return run;
}

function isClear(shaded: Readonly<Span<uint32>>): boolean {
	return shaded[4] == ALL && shaded[0] == 0 && shaded[1] == 0 && shaded[2] == 0;
}

function shadeRows(
	stage: GPUCpuStage,
	shape: Shape,
	ink: Ink,
	axes: int32,
	x0: int32,
	y0: int32,
	x1: int32,
	y1: int32,
): void {
	if ((axes & AXIS_Y) == 0) {
		const count = axes == 0 ? 1 : x1 - x0;
		for (let i = 0; i < count; i++) {
			shade(stage, shape, ink, x0 + i, y0, i);
		}
		if (axes == 0 && isClear(row)) {
			return;
		}
	}
	for (let y = y0; y < y1; y++) {
		const run = runOf(shape, x0, x1, y);
		const count = run.to - run.from;
		if (count <= 0) {
			continue;
		}
		const at = ink.first + (y * ink.width + run.from) * 4;
		if (axes == AXIS_Y) {
			shade(stage, shape, ink, x0, y, 0);
		} else if (axes == BOTH_AXES) {
			for (let i = 0; i < count; i++) {
				shade(stage, shape, ink, run.from + i, y, i);
			}
		}
		if ((axes & AXIS_X) == 0) {
			blendSame(textures[ink.slot].levels[ink.level][at .. at + count * 4], row, count);
		} else {
			const from = axes == AXIS_X ? (run.from - x0) * LANES : 0;
			blendRow(
				textures[ink.slot].levels[ink.level][at .. at + count * 4],
				row[from .. from + count * LANES],
				count,
			);
		}
	}
}

function walk(
	stage: GPUCpuStage,
	shape: Shape,
	ink: Ink,
	area: (stage: GPUCpuStage) => int32,
	x0: int32,
	y0: int32,
	x1: int32,
	y1: int32,
): void {
	const wide = x1 - x0;
	const high = y1 - y0;
	for (let e = 0; e < 4; e++) {
		if (!shape.edges[e].reaches(x0, y0, x1, y1)) {
			return;
		}
	}
	if (wide * high <= FEW_PIXELS) {
		shadeRows(stage, shape, ink, BOTH_AXES, x0, y0, x1, y1);
		return;
	}
	setArea(stage, shape, x0, y0, x1, y1);
	const on = askArea(stage, area);
	if (on == NOTHING) {
		return;
	}
	if ((on & BOTH_AXES) != BOTH_AXES || (on & TEXELS) != 0) {
		shadeRows(stage, shape, ink, on & BOTH_AXES, x0, y0, x1, y1);
	} else if (wide >= high) {
		const middle = x0 + wide / 2;
		walk(stage, shape, ink, area, x0, y0, middle, y1);
		walk(stage, shape, ink, area, middle, y0, x1, y1);
	} else {
		const middle = y0 + high / 2;
		walk(stage, shape, ink, area, x0, y0, x1, middle);
		walk(stage, shape, ink, area, x0, middle, x1, y1);
	}
}

function shadeEachPixel(
	stage: GPUCpuStage,
	shape: Shape,
	ink: Ink,
	x0: int32,
	y0: int32,
	x1: int32,
	y1: int32,
): void {
	for (let y = y0; y < y1; y++) {
		const run = runOf(shape, x0, x1, y);
		for (let x = run.from; x < run.to; x++) {
			const depth = depthAt(shape, ink.depth, x, y);
			if (ink.depth.used && !passes(ink.depth, x, y, depth)) {
				continue;
			}
			setPixel(stage, shape, x, y);
			stage.pixelDepth = depth;
			if (!ink.fragment(stage)) {
				continue;
			}
			if (ink.depth.used) {
				putDepth(ink.depth, x, y, depth);
			}
			if (ink.slot >= 0) {
				const at = ink.first + (y * ink.width + x) * 4;
				blendTexel(
					textures[ink.slot].levels[ink.level],
					at,
					ink.blueFirst,
					ink.state,
					stage.color,
				);
			}
		}
	}
}

function depthAt(shape: Shape, test: DepthTest, x: int32, y: int32): float32 {
	const dx: float32 = (x as float32) + 0.5 - shape.x;
	const dy: float32 = (y as float32) + 0.5 - shape.y;
	return held(test, shape.depth + dx * shape.depthX + dy * shape.depthY);
}

// The pixels of `shape` in the rectangle, whose x1 and y1 are past its last.
export function fill(
	stage: GPUCpuStage,
	shape: Shape,
	ink: Ink,
	x0: int32,
	y0: int32,
	x1: int32,
	y1: int32,
): void {
	if (x1 <= x0 || y1 <= y0) {
		return;
	}
	moving.length = 0;
	for (let k = 0; k < shape.varyings; k++) {
		if (!shape.flat || stepsX[k] != 0.0 || stepsY[k] != 0.0) {
			moving.push(k as int32);
		}
		stage.varyings[k] = starts[k];
		stage.slopesX[k] = stepsX[k];
		stage.slopesY[k] = stepsY[k];
		stage.lows[k] = starts[k];
		stage.highs[k] = starts[k];
		stage.axes[k] = 0;
	}
	stage.pixelShare = 1.0;
	if (!ink.plain) {
		shadeEachPixel(stage, shape, ink, x0, y0, x1, y1);
		return;
	}
	while (row.length < (x1 - x0) * LANES) {
		row.push(0);
	}
	const area = ink.area;
	if (area == null || !shape.flat) {
		shadeRows(stage, shape, ink, BOTH_AXES, x0, y0, x1, y1);
	} else {
		walk(stage, shape, ink, area, x0, y0, x1, y1);
	}
}
