import {
	CMD_BLEND, CMD_EFFECT, CMD_INSTANCE_OFFSET, CMD_VERTEX_OFFSET,
} from "../commandFields";
import { NO_INSTANCE_CLIP, VERTEX_FLOATS, commandHomography } from "../displayList";
import { Homography2D } from "../homography";
import {
	ScissorRect, clippedArea, deviceScaleOf, quadClippedArea, scissorMax, truncated,
} from "../coverage";
import { floatOfBits } from "../floatBits";
import {
	REC_SPRITE_FLOATS, UI_WORDS, WORD_UI_AFFINE, WORD_UI_CLIP_RECT, WORD_UI_COLOR_FILL,
	WORD_UI_ORIGIN_SIZE, WORD_UI_PARAMS0,
} from "../instanceLayout";
import { field } from "./command";
import { device } from "./deviceResources";
import { frame } from "./frame";
import { RecordedFrame, ReplayPass, runScissor, runScope } from "./input";

const BLEND_NONE: int32 = 0;
const BLEND_ALPHA: int32 = 1;

// The device pixels one frame covers, and the instances that cover them.
class CoveredPixels {
	uiInstances: int32 = 0;
	spriteInstances: int32 = 0;
	swapchain: float64 = 0.0;
	targets: float64 = 0.0;
	opaque: float64 = 0.0;
	swapchainPixels: int32 = 0;
	swapchainPass: boolean = false;
}

export const covered: CoveredPixels = new CoveredPixels();

// Starts the pixels of a list that replays into `pass`.
export function coverPass(pass: ReplayPass): void {
	covered.swapchainPass = !pass.target;
	if (covered.swapchainPass && pass.width > 0.0 && pass.height > 0.0) {
		const scale: float32 = frame.dpiScale;
		covered.swapchainPixels = scissorMax(pass.width, scale) * scissorMax(pass.height, scale);
	}
}

function addCoverage(area: float64, opaque: boolean): void {
	if (covered.swapchainPass) {
		covered.swapchain += area;
		if (opaque) { covered.opaque += area; }
	} else {
		covered.targets += area;
	}
}

// What every quad and triangle of one run is measured against.
struct CoveredRun {
	rect: ScissorRect;
	scale: float64;
	shiftX: float64;
	shiftY: float64;
	opaqueBlend: boolean;
}

function coveredRun(
	cmd: Readonly<Span<float32>>, pass: ReplayPass, data: RecordedFrame,
): CoveredRun {
	const scope: int32 = runScope(cmd, data);
	const blend: int32 = field(cmd, CMD_BLEND);
	return {
		rect: runScissor(cmd, pass, data),
		scale: deviceScaleOf(cmd, frame.dpiScale) as float64,
		shiftX: scope >= 0 ? data.scopes[scope] as float64 : 0.0,
		shiftY: scope >= 0 ? data.scopes[scope + 1] as float64 : 0.0,
		opaqueBlend: blend == BLEND_NONE || blend == BLEND_ALPHA,
	};
}

function coverAffineQuad(
	affine: Readonly<Span<float32>>, at: int32, ox: float64, oy: float64, lx0: float64,
	ly0: float64, lx1: float64, ly1: float64, run: CoveredRun, rect: ScissorRect, opaque: boolean,
): void {
	const area: float64 = quadClippedArea(
		affine, at, ox + run.shiftX, oy + run.shiftY, lx0, ly0, lx1, ly1, run.scale, rect,
	);
	addCoverage(area, opaque && run.opaqueBlend);
}

function uiLane(words: Readonly<Span<uint32>>, at: int32): float64 {
	return floatOfBits(words[at]) as float64;
}

function deviceEdge(edge: float64, shift: float64, scale: float64): int32 {
	return Math.round((edge + shift) * scale) as int32;
}

// The run's scissor narrowed by the instance's own clip lane, which is snapped to device
// pixels before the scope's whole-pixel shift.
function instanceRect(run: CoveredRun, ui: Readonly<Span<uint32>>, at: int32): ScissorRect {
	const rect: ScissorRect = run.rect;
	const c: int32 = at + WORD_UI_CLIP_RECT;
	if (floatOfBits(ui[c + 2]) >= NO_INSTANCE_CLIP) { return rect; }
	return {
		x0: Math.max(deviceEdge(uiLane(ui, c), run.shiftX, run.scale), rect.x0),
		y0: Math.max(deviceEdge(uiLane(ui, c + 1), run.shiftY, run.scale), rect.y0),
		x1: Math.min(deviceEdge(uiLane(ui, c + 2), run.shiftX, run.scale), rect.x1),
		y1: Math.min(deviceEdge(uiLane(ui, c + 3), run.shiftY, run.scale), rect.y1),
	};
}

export function coverUiRun(
	cmd: Readonly<Span<float32>>, count: int32, pass: ReplayPass, data: RecordedFrame,
): void {
	covered.uiInstances += count;
	const ui: Readonly<Span<uint32>> = data.ui;
	if (ui.length == 0) { return; }
	const run: CoveredRun = coveredRun(cmd, pass, data);
	const effected: boolean = field(cmd, CMD_EFFECT) >= 0;
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = (field(cmd, CMD_INSTANCE_OFFSET) + i) * UI_WORDS;
		const a: int32 = at + WORD_UI_AFFINE;
		const affine: float32[4] = [
			floatOfBits(ui[a]), floatOfBits(ui[a + 1]),
			floatOfBits(ui[a + 2]), floatOfBits(ui[a + 3]),
		];
		const mode: int32 = truncated(uiLane(ui, at + WORD_UI_PARAMS0));
		const sx: float64 = Math.hypot(affine[0] as float64, affine[1] as float64) * run.scale;
		const sy: float64 = Math.hypot(affine[2] as float64, affine[3] as float64) * run.scale;
		const s: float64 = Math.sqrt(sx * sy);
		const aa: float64 = (mode == 2 || s <= 0.0) ? 0.0 : 1.0 / s;
		const ix: float64 = aa;
		const iy: float64 = mode == 5 ? 0.0 : aa;
		const opaqueFill: boolean = (ui[at + WORD_UI_COLOR_FILL] >> 24) == 0xFF;
		const origin: int32 = at + WORD_UI_ORIGIN_SIZE;
		coverAffineQuad(
			affine, 0, uiLane(ui, origin), uiLane(ui, origin + 1), -ix, -iy,
			uiLane(ui, origin + 2) + ix, uiLane(ui, origin + 3) + iy, run,
			instanceRect(run, ui, at), mode == 0 && opaqueFill && !effected,
		);
	}
}

export function coverSpriteRun(
	cmd: Readonly<Span<float32>>, count: int32, pass: ReplayPass, data: RecordedFrame,
): void {
	covered.spriteInstances += count;
	const sprites: Readonly<Span<float32>> = data.sprites;
	if (sprites.length == 0) { return; }
	const run: CoveredRun = coveredRun(cmd, pass, data);
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = (field(cmd, CMD_INSTANCE_OFFSET) + i) * REC_SPRITE_FLOATS;
		coverAffineQuad(
			sprites, at, sprites[at + 4] as float64, sprites[at + 5] as float64, 0.0, 0.0,
			sprites[at + 6] as float64, sprites[at + 7] as float64, run, run.rect, false,
		);
	}
}

export function coverVertexRun(
	cmd: Readonly<Span<float32>>, count: int32, view: uint32, pass: ReplayPass, data: RecordedFrame,
): void {
	const vertices: Readonly<Span<float32>> = data.vertices;
	if (vertices.length == 0) { return; }
	const run: CoveredRun = coveredRun(cmd, pass, data);
	const first: int32 = field(cmd, CMD_VERTEX_OFFSET) * VERTEX_FLOATS;
	const plain: boolean = view == device.whiteView && field(cmd, CMD_EFFECT) < 0 &&
		run.opaqueBlend;
	const m: Homography2D = commandHomography(cmd, 0);
	let triangle: float64[6] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
	for (let i: int32 = 0; i + 2 < count; i += 3) {
		let opaque: boolean = plain;
		let seen: boolean = true;
		for (let k: int32 = 0; k < 3; k++) {
			const p: int32 = first + (i + k) * VERTEX_FLOATS;
			const x: float32 = vertices[p];
			const y: float32 = vertices[p + 1];
			const w: float32 = m.g * x + m.h * y + m.i;
			if (!(w > 0.0)) { seen = false; }
			const px: float64 = ((m.a * x + m.c * y + m.tx) / w) as float64;
			const py: float64 = ((m.b * x + m.d * y + m.ty) / w) as float64;
			triangle[k * 2] = (px + run.shiftX) * run.scale;
			triangle[k * 2 + 1] = (py + run.shiftY) * run.scale;
			if (vertices[p + 7] < 1.0) { opaque = false; }
		}
		if (seen) { addCoverage(clippedArea(triangle[0..6], 3, run.rect), opaque); }
	}
}

export function coveredInt(pixels: float64): int32 {
	return pixels >= 2147483647.0 ? 2147483647 : truncated(pixels + 0.5);
}
