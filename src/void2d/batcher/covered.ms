import { CMD_EFFECT, CMD_INSTANCE_OFFSET, CMD_VERTEX_OFFSET } from "../commandFields";
import { NO_INSTANCE_CLIP, VERTEX_FLOATS, commandHomography } from "../displayList";
import { Homography2D } from "../homography";
import {
	ScissorRect, clippedArea, deviceScaleOf, quadClippedArea, scissorRectOf, scopeAt, truncated,
} from "../coverage";
import { floatOfBits } from "../floatBits";
import {
	REC_SPRITE_FLOATS, UI_WORDS, WORD_UI_AFFINE, WORD_UI_CLIP_RECT, WORD_UI_COLOR_FILL,
	WORD_UI_ORIGIN_SIZE, WORD_UI_PARAMS0,
} from "../instanceLayout";
import { field } from "./command";
import { device } from "./deviceResources";
import { frame } from "./frame";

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

function addCoverage(area: float64, opaque: boolean): void {
	if (covered.swapchainPass) {
		covered.swapchain += area;
		if (opaque) { covered.opaque += area; }
	} else {
		covered.targets += area;
	}
}

function opaqueBlend(blend: int32): boolean { return blend == BLEND_NONE || blend == BLEND_ALPHA; }

function coverAffineQuad(
	affine: Readonly<Span<float32>>, at: int32, ox: float64, oy: float64, lx0: float64,
	ly0: float64, lx1: float64, ly1: float64, cmd: Readonly<Span<float32>>,
	scopes: Readonly<Span<float32>>, scope: int32, rect: ScissorRect, opaque: boolean,
	blend: int32,
): void {
	const shiftX: float64 = scope >= 0 ? scopes[scope] as float64 : 0.0;
	const shiftY: float64 = scope >= 0 ? scopes[scope + 1] as float64 : 0.0;
	const area: float64 = quadClippedArea(
		affine, at, ox + shiftX, oy + shiftY, lx0, ly0, lx1, ly1,
		deviceScaleOf(cmd, frame.dpiScale) as float64, rect,
	);
	addCoverage(area, opaque && opaqueBlend(blend));
}

function uiLane(words: Readonly<Span<uint32>>, at: int32): float64 {
	return floatOfBits(words[at]) as float64;
}

function deviceEdge(edge: float64, shift: float64, scale: float64): int32 {
	return Math.round((edge + shift) * scale) as int32;
}

// The run's scissor narrowed by the instance's own clip lane, which is snapped to device
// pixels before the scope's whole-pixel shift.
function instanceRect(
	rect: ScissorRect, cpuUi: Readonly<Span<uint32>>, at: int32, scale: float64,
	shiftX: float64, shiftY: float64,
): ScissorRect {
	const c: int32 = at + WORD_UI_CLIP_RECT;
	if (floatOfBits(cpuUi[c + 2]) >= NO_INSTANCE_CLIP) { return rect; }
	const x0: int32 = deviceEdge(uiLane(cpuUi, c), shiftX, scale);
	const y0: int32 = deviceEdge(uiLane(cpuUi, c + 1), shiftY, scale);
	const x1: int32 = deviceEdge(uiLane(cpuUi, c + 2), shiftX, scale);
	const y1: int32 = deviceEdge(uiLane(cpuUi, c + 3), shiftY, scale);
	return {
		x0: x0 > rect.x0 ? x0 : rect.x0, y0: y0 > rect.y0 ? y0 : rect.y0,
		x1: x1 < rect.x1 ? x1 : rect.x1, y1: y1 < rect.y1 ? y1 : rect.y1,
	};
}

export function coverUiRun(
	cmd: Readonly<Span<float32>>, count: int32, blend: int32, fbW: float32, fbH: float32,
	scopes: Readonly<Span<float32>>, scopeCount: int32, cpuUi: Readonly<Span<uint32>>,
): void {
	if (cpuUi.length == 0) { return; }
	const scope: int32 = scopeAt(cmd, scopeCount, scopes.length > 0);
	const rect: ScissorRect = scissorRectOf(cmd, scopes, scope, frame.dpiScale, fbW, fbH);
	const scale: float64 = deviceScaleOf(cmd, frame.dpiScale) as float64;
	const shiftX: float64 = scope >= 0 ? scopes[scope] as float64 : 0.0;
	const shiftY: float64 = scope >= 0 ? scopes[scope + 1] as float64 : 0.0;
	const effected: boolean = field(cmd, CMD_EFFECT) >= 0;
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = (field(cmd, CMD_INSTANCE_OFFSET) + i) * UI_WORDS;
		const a: int32 = at + WORD_UI_AFFINE;
		const affine: float32[4] = [
			floatOfBits(cpuUi[a]), floatOfBits(cpuUi[a + 1]),
			floatOfBits(cpuUi[a + 2]), floatOfBits(cpuUi[a + 3]),
		];
		const mode: int32 = truncated(uiLane(cpuUi, at + WORD_UI_PARAMS0));
		const sx: float64 = Math.hypot(affine[0] as float64, affine[1] as float64) * scale;
		const sy: float64 = Math.hypot(affine[2] as float64, affine[3] as float64) * scale;
		const s: float64 = Math.sqrt(sx * sy);
		const aa: float64 = (mode == 2 || s <= 0.0) ? 0.0 : 1.0 / s;
		const ix: float64 = aa;
		const iy: float64 = mode == 5 ? 0.0 : aa;
		const opaqueFill: boolean = (cpuUi[at + WORD_UI_COLOR_FILL] >> 24) == 0xFF;
		const origin: int32 = at + WORD_UI_ORIGIN_SIZE;
		coverAffineQuad(
			affine, 0, uiLane(cpuUi, origin), uiLane(cpuUi, origin + 1), -ix, -iy,
			uiLane(cpuUi, origin + 2) + ix, uiLane(cpuUi, origin + 3) + iy, cmd, scopes, scope,
			instanceRect(rect, cpuUi, at, scale, shiftX, shiftY),
			mode == 0 && opaqueFill && !effected, blend,
		);
	}
}

export function coverSpriteRun(
	cmd: Readonly<Span<float32>>, count: int32, blend: int32, fbW: float32, fbH: float32,
	scopes: Readonly<Span<float32>>, scopeCount: int32, cpuSprites: Readonly<Span<float32>>,
): void {
	if (cpuSprites.length == 0) { return; }
	const scope: int32 = scopeAt(cmd, scopeCount, scopes.length > 0);
	const rect: ScissorRect = scissorRectOf(cmd, scopes, scope, frame.dpiScale, fbW, fbH);
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = (field(cmd, CMD_INSTANCE_OFFSET) + i) * REC_SPRITE_FLOATS;
		coverAffineQuad(
			cpuSprites, at, cpuSprites[at + 4] as float64, cpuSprites[at + 5] as float64, 0.0, 0.0,
			cpuSprites[at + 6] as float64, cpuSprites[at + 7] as float64, cmd, scopes, scope, rect,
			false, blend,
		);
	}
}

export function coverVertexRun(
	cmd: Readonly<Span<float32>>, count: int32, blend: int32, view: uint32, fbW: float32,
	fbH: float32, scopes: Readonly<Span<float32>>, scopeCount: int32,
	cpuVertices: Readonly<Span<float32>>,
): void {
	if (cpuVertices.length == 0) { return; }
	const scope: int32 = scopeAt(cmd, scopeCount, scopes.length > 0);
	const rect: ScissorRect = scissorRectOf(cmd, scopes, scope, frame.dpiScale, fbW, fbH);
	const scale: float64 = deviceScaleOf(cmd, frame.dpiScale) as float64;
	const shiftX: float64 = scope >= 0 ? scopes[scope] as float64 : 0.0;
	const shiftY: float64 = scope >= 0 ? scopes[scope + 1] as float64 : 0.0;
	const first: int32 = field(cmd, CMD_VERTEX_OFFSET) * VERTEX_FLOATS;
	const plain: boolean = view == device.whiteView && field(cmd, CMD_EFFECT) < 0 &&
		opaqueBlend(blend);
	const m: Homography2D = commandHomography(cmd, 0);
	let triangle: float64[6] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
	for (let i: int32 = 0; i + 2 < count; i += 3) {
		let opaque: boolean = plain;
		let seen: boolean = true;
		for (let k: int32 = 0; k < 3; k++) {
			const p: int32 = first + (i + k) * VERTEX_FLOATS;
			const x: float32 = cpuVertices[p];
			const y: float32 = cpuVertices[p + 1];
			const w: float32 = m.g * x + m.h * y + m.i;
			if (!(w > 0.0)) { seen = false; }
			const px: float64 = ((m.a * x + m.c * y + m.tx) / w) as float64;
			const py: float64 = ((m.b * x + m.d * y + m.ty) / w) as float64;
			triangle[k * 2] = (px + shiftX) * scale;
			triangle[k * 2 + 1] = (py + shiftY) * scale;
			if (cpuVertices[p + 7] < 1.0) { opaque = false; }
		}
		if (seen) { addCoverage(clippedArea(triangle[0..6], 3, rect), opaque); }
	}
}

export function coveredInt(pixels: float64): int32 {
	return pixels >= 2147483647.0 ? 2147483647 : truncated(pixels + 0.5);
}
