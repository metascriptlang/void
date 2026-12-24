import { Scene2D, GraphicsMesh } from "../node";
import { GRADIENT_RAMP_FLOATS } from "../displayList";
import { drawMeshRange, setEffect, setGradientEffect } from "../draw";
import { Color, Transform2D, rgba } from "../types";
import { BlendMode } from "../../gpu/state";
import {
	GraphicsOpKind, GRAPHICS_OP_FLOATS, GFX_OP_KIND, GFX_OP_INDEX_OFFSET, GFX_OP_INDEX_COUNT,
	GFX_OP_SPACE, GFX_OP_DITHER, GFX_OP_MIDDLE, GFX_OP_COLOR0, GFX_OP_COLOR1, GFX_OP_COLOR2,
	GFX_OP_PARAMS,
} from "../graphics";
import { emitPictureMask } from "./mask";

export function emitGraphics(
	s: Scene2D, i: int32, world: Transform2D, na: float32, blend: BlendMode,
): void {
	if (emitPictureMask(s, i, world, na)) { return; }
	const geometry: GraphicsMesh = s.meshes[s.payloads[i]];
	const ops: float32[] = geometry.records;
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
			if (kind == GraphicsOpKind.Mesh as int32) {
				setEffect(
					s.colorMatrixOf(i), s.paints[i].colorAdd, s.paints[i].colorKey,
				);
				drawMeshRange(
					geometry.mesh, geometry.edges, geometry.indices, offset, count,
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

function rampFloats(kind: int32): int32 {
	const ramped: boolean = kind == GraphicsOpKind.LinearRamp as int32 ||
		kind == GraphicsOpKind.FocalRadialRamp as int32;
	return ramped ? GRADIENT_RAMP_FLOATS : 0;
}
