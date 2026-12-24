import { GraphicsMesh } from "../node";
import { Color } from "../types";
import { GradientSpace } from "../gradient";

export enum GraphicsOpKind {
	Mesh,
	LinearGradient,
	RadialGradient,
	SlashPattern,
	CheckerPattern,
	LinearRamp,
	FocalRadialRamp,
	Round,
}

export const GRAPHICS_OP_FLOATS: int32 = 24;
export const GFX_OP_KIND: int32 = 0;
export const GFX_OP_INDEX_OFFSET: int32 = 1;
export const GFX_OP_INDEX_COUNT: int32 = 2;
export const GFX_OP_SPACE: int32 = 3;
export const GFX_OP_DITHER: int32 = 4;
export const GFX_OP_MIDDLE: int32 = 5;
// A Round's corner radius and, for a ring, its width; the box is x, y, w and h in the params.
export const GFX_OP_RADIUS: int32 = 5;
export const GFX_OP_RING: int32 = 6;
export const GFX_OP_COLOR0: int32 = 8;
export const GFX_OP_COLOR1: int32 = 12;
export const GFX_OP_COLOR2: int32 = 16;
export const GFX_OP_PARAMS: int32 = 20;

export function countMeshIndex(n: GraphicsMesh): void {
	const total: int32 = n.records.length as int32;
	let base: int32 = total - GRAPHICS_OP_FLOATS;
	if (base < 0 || (n.records[base + GFX_OP_KIND] as int32) != (GraphicsOpKind.Mesh as int32)) {
		base = total;
		for (let i: int32 = 0; i < GRAPHICS_OP_FLOATS; i++) { n.records.push(0.0 as float32); }
		n.records[base + GFX_OP_KIND] = (GraphicsOpKind.Mesh as int32) as float32;
		n.records[base + GFX_OP_INDEX_OFFSET] = n.indices.length as float32;
	}
	n.records[base + GFX_OP_INDEX_COUNT] = n.records[base + GFX_OP_INDEX_COUNT] + 1.0;
}

export function appendOp(
	n: GraphicsMesh,
	kind: GraphicsOpKind,
	indexOffset: int32,
	indexCount: int32,
	space: GradientSpace,
	dither: boolean,
	middle: float32,
	c0: Color,
	c1: Color,
	c2: Color,
	p0: float32,
	p1: float32,
	p2: float32,
	p3: float32,
): void {
	const base: int32 = n.records.length as int32;
	for (let i: int32 = 0; i < GRAPHICS_OP_FLOATS; i++) { n.records.push(0.0 as float32); }
	n.records[base + GFX_OP_KIND] = (kind as int32) as float32;
	n.records[base + GFX_OP_INDEX_OFFSET] = indexOffset as float32;
	n.records[base + GFX_OP_INDEX_COUNT] = indexCount as float32;
	n.records[base + GFX_OP_SPACE] = (space as int32) as float32;
	n.records[base + GFX_OP_DITHER] = dither ? 1.0 : 0.0;
	n.records[base + GFX_OP_MIDDLE] = middle;
	n.records[base + GFX_OP_COLOR0] = c0.r;
	n.records[base + GFX_OP_COLOR0 + 1] = c0.g;
	n.records[base + GFX_OP_COLOR0 + 2] = c0.b;
	n.records[base + GFX_OP_COLOR0 + 3] = c0.a;
	n.records[base + GFX_OP_COLOR1] = c1.r;
	n.records[base + GFX_OP_COLOR1 + 1] = c1.g;
	n.records[base + GFX_OP_COLOR1 + 2] = c1.b;
	n.records[base + GFX_OP_COLOR1 + 3] = c1.a;
	n.records[base + GFX_OP_COLOR2] = c2.r;
	n.records[base + GFX_OP_COLOR2 + 1] = c2.g;
	n.records[base + GFX_OP_COLOR2 + 2] = c2.b;
	n.records[base + GFX_OP_COLOR2 + 3] = c2.a;
	n.records[base + GFX_OP_PARAMS] = p0;
	n.records[base + GFX_OP_PARAMS + 1] = p1;
	n.records[base + GFX_OP_PARAMS + 2] = p2;
	n.records[base + GFX_OP_PARAMS + 3] = p3;
}

export struct RoundShape {
	x: float32;
	y: float32;
	w: float32;
	h: float32;
	radius: float32;
	// 0 for a filled shape, else the width of the band inside its edge.
	ring: float32;
}

export function appendRound(
	n: GraphicsMesh, indexOffset: int32, indexCount: int32, shape: RoundShape, color: Color,
): void {
	const base: int32 = n.records.length as int32;
	appendOp(n, GraphicsOpKind.Round, indexOffset, indexCount, GradientSpace.Srgb, false, shape.radius,
		color, color, color, shape.x, shape.y, shape.w, shape.h);
	n.records[base + GFX_OP_RING] = shape.ring;
}

export function roundAt(records: Readonly<Span<float32>>, base: int32): RoundShape {
	return {
		x: records[base + GFX_OP_PARAMS],
		y: records[base + GFX_OP_PARAMS + 1],
		w: records[base + GFX_OP_PARAMS + 2],
		h: records[base + GFX_OP_PARAMS + 3],
		radius: records[base + GFX_OP_RADIUS],
		ring: records[base + GFX_OP_RING],
	};
}
