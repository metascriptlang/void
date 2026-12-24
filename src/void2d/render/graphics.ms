import { Scene2D, GraphicsMesh } from "../node";
import { GRADIENT_RAMP_FLOATS, NO_SHADER } from "../displayList";
import {
	currentRenderScale, drawMeshRange, drawUiInstance, setEffect, setGradientEffect,
} from "../draw";
import { InstanceMode, UiInstance, uiInstance } from "../instance";
import { Color, Transform2D, Vec2, rgba, vec2 } from "../types";
import { BlendMode } from "../../gpu/state";
import {
	GraphicsOpKind, GRAPHICS_OP_FLOATS, GFX_OP_KIND, GFX_OP_INDEX_OFFSET, GFX_OP_INDEX_COUNT,
	GFX_OP_SPACE, GFX_OP_DITHER, GFX_OP_MIDDLE, GFX_OP_COLOR0, GFX_OP_COLOR1, GFX_OP_COLOR2,
	GFX_OP_PARAMS, RoundShape, roundAt,
} from "../graphics";
import { sharedGlyphView } from "./box";
import { emitPictureMask } from "./mask";

const ROUND_MIN_HALF: float32 = 1.5;

// How many device pixels one local unit is, or 0 for a map that turns a circle into an ellipse.
function evenScale(world: Transform2D): float32 {
	const x: float32 = world.a * world.a + world.b * world.b;
	const y: float32 = world.c * world.c + world.d * world.d;
	const lean: float32 = world.a * world.c + world.b * world.d;
	const slack: float32 = 0.001 * (x + y);
	if (Math.abs(x - y) > slack || Math.abs(lean) > slack) { return 0.0; }
	return (Math.sqrt((x + y) * 0.5) as float32) * currentRenderScale();
}

// GPUI draws a circle and a rounded rect as a quad with corner radii (window.rs:5298 @a923622). Under
// 1.5 device pixels from the middle to an edge the quad's one-pixel ramp makes a dot too heavy, and a
// band under a pixel is widened to one, so those stay the mesh.
function roundFits(shape: RoundShape, scale: float32): boolean {
	const half: float32 = Math.min(shape.w, shape.h) * 0.5 * scale;
	if (shape.ring <= 0.0) { return half >= ROUND_MIN_HALF; }
	return shape.ring * scale >= 1.0 && half - shape.ring * scale >= ROUND_MIN_HALF;
}

// Whether a Graphics is drawn by formula as a whole: its boxes and its mesh are two pipelines, so one
// that holds both would be a draw for each change between them where h2d draws one.
function allRoundFit(ops: Readonly<Span<float32>>, scale: float32): boolean {
	if (scale <= 0.0) { return false; }
	for (let oi: int32 = 0; oi < ops.length; oi += GRAPHICS_OP_FLOATS) {
		if (ops[oi + GFX_OP_KIND] as int32 != GraphicsOpKind.Round as int32) { return false; }
		if (!roundFits(roundAt(ops, oi), scale)) { return false; }
	}
	return true;
}

function roundInstance(shape: RoundShape, world: Transform2D, color: Color): UiInstance {
	const at: Vec2 = vec2(shape.x, shape.y) * world;
	const r: float32 = shape.radius;
	const band: float32 = shape.ring;
	const filled: UiInstance = {
		...uiInstance(InstanceMode.Box, world, at.x, at.y, shape.w, shape.h, color),
		uvRadii: [r, r, r, r],
	};
	if (band <= 0.0) { return filled; }
	return {
		...filled, fill: rgba(color.r, color.g, color.b, 0.0), border: color,
		borders: [band, band, band, band],
	};
}

export function emitGraphics(
	s: Scene2D, i: int32, world: Transform2D, na: float32, blend: BlendMode,
): void {
	if (emitPictureMask(s, i, world, na)) { return; }
	const geometry: GraphicsMesh = s.meshes[s.payloads[i]];
	const plain: boolean = s.shaderOf(i) == NO_SHADER && geometry.source.view() == 0;
	const ops: float32[] = geometry.records;
	const byFormula: boolean = plain && allRoundFit(ops, evenScale(world));
	const opTotal: int32 = ops.length as int32;
	if (opTotal == 0) {
		drawMeshRange(
			geometry.mesh, geometry.edges, geometry.indices, 0,
			geometry.indices.length as int32, geometry.source.view(),
			geometry.alphaPremultiplied, blend, world, na);
	} else {
		const stride: int32 = GRAPHICS_OP_FLOATS;
		for (let oi: int32 = 0; oi + stride <= opTotal; oi += stride) {
			const kind: int32 = ops[oi + GFX_OP_KIND] as int32;
			const offset: int32 = ops[oi + GFX_OP_INDEX_OFFSET] as int32;
			const count: int32 = ops[oi + GFX_OP_INDEX_COUNT] as int32;
			if (byFormula) {
				setEffect(
					s.colorMatrixOf(i), s.paints[i].colorAdd, s.paints[i].colorKey,
				);
				const color: Color = rgba(
					ops[oi + GFX_OP_COLOR0], ops[oi + GFX_OP_COLOR0 + 1],
					ops[oi + GFX_OP_COLOR0 + 2], ops[oi + GFX_OP_COLOR0 + 3] * na);
				drawUiInstance(sharedGlyphView(), blend, roundInstance(roundAt(ops, oi), world, color));
			} else if (solidAt(ops, oi)) {
				setEffect(
					s.colorMatrixOf(i), s.paints[i].colorAdd, s.paints[i].colorKey,
				);
				let joined: int32 = count;
				while (oi + stride < opTotal && solidAt(ops, oi + stride)) {
					oi += stride;
					joined += ops[oi + GFX_OP_INDEX_COUNT] as int32;
				}
				drawMeshRange(
					geometry.mesh, geometry.edges, geometry.indices, offset, joined,
					geometry.source.view(), geometry.alphaPremultiplied, blend, world, na);
			} else {
				const c0: Color = rgba(
					ops[oi + GFX_OP_COLOR0], ops[oi + GFX_OP_COLOR0 + 1],
					ops[oi + GFX_OP_COLOR0 + 2], ops[oi + GFX_OP_COLOR0 + 3]);
				const c1: Color = rgba(
					ops[oi + GFX_OP_COLOR1], ops[oi + GFX_OP_COLOR1 + 1],
					ops[oi + GFX_OP_COLOR1 + 2], ops[oi + GFX_OP_COLOR1 + 3]);
				const c2: Color = rgba(
					ops[oi + GFX_OP_COLOR2], ops[oi + GFX_OP_COLOR2 + 1],
					ops[oi + GFX_OP_COLOR2 + 2], ops[oi + GFX_OP_COLOR2 + 3]);
				const rampAt: int32 = rampFloats(kind) > 0
					? (ops[oi + GFX_OP_PARAMS + 3] as int32) * GRADIENT_RAMP_FLOATS : 0;
				setGradientEffect(
					s.colorMatrixOf(i), s.paints[i].colorAdd, s.paints[i].colorKey,
					kind, ops[oi + GFX_OP_SPACE] as int32,
					ops[oi + GFX_OP_DITHER] != 0.0, ops[oi + GFX_OP_MIDDLE],
					ops[oi + GFX_OP_PARAMS], ops[oi + GFX_OP_PARAMS + 1],
					ops[oi + GFX_OP_PARAMS + 2], ops[oi + GFX_OP_PARAMS + 3],
					c0, c1, c2, geometry.ramps[rampAt..rampAt + rampFloats(kind)]);
				drawMeshRange(
					geometry.mesh, geometry.edges, geometry.indices, offset, count, 0, false,
					blend, world, na);
			}
		}
	}
}

function solidAt(ops: Readonly<Span<float32>>, oi: int32): boolean {
	const kind: int32 = ops[oi + GFX_OP_KIND] as int32;
	return kind == GraphicsOpKind.Mesh as int32 || kind == GraphicsOpKind.Round as int32;
}

function rampFloats(kind: int32): int32 {
	const ramped: boolean = kind == GraphicsOpKind.LinearRamp as int32 ||
		kind == GraphicsOpKind.FocalRadialRamp as int32;
	return ramped ? GRADIENT_RAMP_FLOATS : 0;
}
