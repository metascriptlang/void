import { void2dWhiteView } from "../batcher";
import {
	VERTEX_FLOATS, DrawContext2D, currentContext, pushVertex as pushVertexRaw, repeatVertex,
	Pipeline,
} from "../displayList";
import { Vec2, Color, Tile, Transform2D } from "../types";
import { sqrtf } from "../../math/mat4";
import { BlendMode } from "../../gpu/state";
import { useRun } from "./run";
import { currentRenderScale } from "./targets";

function pushVertex(
	x: float32, y: float32, u: float32, v: float32,
	r: float32, g: float32, b: float32, a: float32,
): int32 {
	const ctx: DrawContext2D = currentContext();
	return pushVertexRaw(x - ctx.originX, y - ctx.originY, u, v, r, g, b, a);
}

function quad(
	view: uint32, premultiplied: boolean, blend: BlendMode,
	x: float32, y: float32, w: float32, h: float32, c: Color,
	u0: float32, v0: float32, u1: float32, v1: float32,
): void {
	useRun(Pipeline.Vertex, view, premultiplied, blend);
	const x1: float32 = x + w;
	const y1: float32 = y + h;
	const near: int32 = pushVertex(x, y, u0, v0, c.r, c.g, c.b, c.a);
	pushVertex(x1, y, u1, v0, c.r, c.g, c.b, c.a);
	const far: int32 = pushVertex(x1, y1, u1, v1, c.r, c.g, c.b, c.a);
	repeatVertex(near);
	repeatVertex(far);
	pushVertex(x, y1, u0, v1, c.r, c.g, c.b, c.a);
}

export function drawRect(pos: Vec2, size: Vec2, color: Color, blend: BlendMode): void {
	quad(void2dWhiteView(), false, blend, pos.x, pos.y, size.x, size.y, color, 0.0, 0.0, 1.0, 1.0);
}

export function drawImage(t: Tile, pos: Vec2, size: Vec2, tint: Color, blend: BlendMode): void {
	quad(t.source.view(), t.alphaPremultiplied, blend, pos.x, pos.y, size.x, size.y, tint,
		t.u0, t.v0, t.u1, t.v1);
}

// ===== arbitrary-corner quads (for rotated/affine nodes; a=TL b=TR c=BR d=BL) =====

function quad4(
	view: uint32, premultiplied: boolean, blend: BlendMode, a: Vec2, b: Vec2, c: Vec2, d: Vec2,
	u0: float32, v0: float32, u1: float32, v1: float32, color: Color,
): void {
	useRun(Pipeline.Vertex, view, premultiplied, blend);
	const near: int32 = pushVertex(a.x, a.y, u0, v0, color.r, color.g, color.b, color.a);
	pushVertex(b.x, b.y, u1, v0, color.r, color.g, color.b, color.a);
	const far: int32 = pushVertex(c.x, c.y, u1, v1, color.r, color.g, color.b, color.a);
	repeatVertex(near);
	repeatVertex(far);
	pushVertex(d.x, d.y, u0, v1, color.r, color.g, color.b, color.a);
}

export function fillQuad(a: Vec2, b: Vec2, c: Vec2, d: Vec2, color: Color, blend: BlendMode): void {
	quad4(void2dWhiteView(), false, blend, a, b, c, d, 0.0, 0.0, 1.0, 1.0, color);
}

export function imageQuad(
	t: Tile,
	a: Vec2,
	b: Vec2,
	c: Vec2,
	d: Vec2,
	color: Color,
	blend: BlendMode,
): void {
	quad4(t.source.view(), t.alphaPremultiplied, blend, a, b, c, d, t.u0, t.v0, t.u1, t.v1, color);
}

// explicit-UV textured quad — ScaleGrid 9-slice cells carry their own UV sub-rect.
export function imageQuadUV(
	view: uint32, premultiplied: boolean, u0: float32, v0: float32, u1: float32, v1: float32,
	a: Vec2, b: Vec2, c: Vec2, d: Vec2, color: Color, blend: BlendMode,
): void {
	quad4(view, premultiplied, blend, a, b, c, d, u0, v0, u1, v1, color);
}

// ===== world-space geometry from a retained local-space mesh =====

// A Label's glyphs and a Graphics' triangles are built once in LOCAL space and kept on the
// node. Before P1 each owned an sg_buffer and was drawn with an object matrix in the shader,
// which is why at most about 126 of them could exist at all. Now the mesh is transformed
// here and appended to the frame's stream, so any number of them share one buffer and one
// draw per state run. P2 gives the transform back to the GPU as a per-instance affine; until
// then the CPU does it, which is what the old dynamic path already did for every Rect.
export const FRINGE_HALF_WIDTH: float32 = 0.5;
export const EDGE_FLOATS: int32 = 11;
export const EDGE_NORMAL_BEFORE: int32 = 0;
export const EDGE_NORMAL_AFTER: int32 = 2;
export const EDGE_SHIFT: int32 = 4;
export const EDGE_LIMIT_BEFORE: int32 = 5;
export const EDGE_LIMIT_AFTER: int32 = 6;
export const EDGE_UV: int32 = 7;
const EDGE_MITER_LIMIT: float32 = 4.0;
const EDGE_PARALLEL: float32 = 0.0001;

struct Collapse {
	t: float32;
	extent: float32;
	coverage: float32;
}

// One edge line's move under its inset limit, in local units. Past the limit the body
// collapses to the centre line at coverage limit / reach and the fringe reaches one device
// pixel from it, so the tent sums to the thickness at any pixel phase.
function collapsed(t: float32, limit: float32, inward: boolean): Collapse {
	const reach: float32 = t < 0.0 ? -t : t;
	if (!(reach > limit) || reach <= 0.0) { return { t: t, extent: reach, coverage: 1.0 }; }
	const extent: float32 = inward ? limit : 2.0 * reach - limit;
	return { t: t * extent / reach, extent: extent, coverage: inward ? limit / reach : 1.0 };
}

struct EdgeMove {
	x: float32;
	y: float32;
	coverage: float32;
}

function normalScale(m: Transform2D, inverseDet: float32, nx: float32, ny: float32): float32 {
	const x: float32 = (m.d * nx - m.b * ny) * inverseDet;
	const y: float32 = (m.a * ny - m.c * nx) * inverseDet;
	return sqrtf(x * x + y * y);
}

function edgeMove(
	edges: float32[],
	e: int32,
	m: Transform2D,
	inverseDet: float32,
	worldPerDevice: float32,
): EdgeMove {
	const n1x: float32 = edges[e + EDGE_NORMAL_BEFORE];
	const n1y: float32 = edges[e + EDGE_NORMAL_BEFORE + 1];
	const n2x: float32 = edges[e + EDGE_NORMAL_AFTER];
	const n2y: float32 = edges[e + EDGE_NORMAL_AFTER + 1];
	const shift: float32 = edges[e + EDGE_SHIFT] * worldPerDevice;
	const inward: boolean = shift < 0.0;
	const along1: Collapse = collapsed(
		shift * normalScale(m, inverseDet, n1x, n1y), edges[e + EDGE_LIMIT_BEFORE], inward);
	const along2: Collapse = collapsed(
		shift * normalScale(m, inverseDet, n2x, n2y), edges[e + EDGE_LIMIT_AFTER], inward);
	const t1: float32 = along1.t;
	const t2: float32 = along2.t;
	const coverage: float32 =
		along1.coverage < along2.coverage ? along1.coverage : along2.coverage;
	const extent: float32 = along1.extent > along2.extent ? along1.extent : along2.extent;
	const det: float32 = n1x * n2y - n1y * n2x;
	let x: float32 = n1x * t1;
	let y: float32 = n1y * t1;
	if (det > EDGE_PARALLEL || det < -EDGE_PARALLEL) {
		x = (t1 * n2y - t2 * n1y) / det;
		y = (n1x * t2 - n2x * t1) / det;
	}
	const length: float32 = sqrtf(x * x + y * y);
	const longest: float32 = EDGE_MITER_LIMIT * extent;
	if (length > longest && length > 0.0) {
		x = x * longest / length;
		y = y * longest / length;
	}
	return { x: x, y: y, coverage: coverage };
}

// Where each vertex of the range being drawn was written, by its distance from the range's first
// one.
const written: int32[] = [];

export function drawMeshRange(
	mesh: float32[],
	edges: float32[],
	indices: int32[],
	indexOffset: int32,
	indexCount: int32,
	view: uint32,
	premultiplied: boolean,
	blend: BlendMode,
	world: Transform2D,
	alpha: float32,
): void {
	const upto: int32 = indexOffset + indexCount;
	if (indexCount <= 0 || upto > (indices.length as int32)) { return; }
	useRun(Pipeline.Vertex, view == 0 ? void2dWhiteView() : view, premultiplied, blend);
	const det: float32 = world.a * world.d - world.b * world.c;
	const scale: float32 = currentRenderScale();
	const extrudes: boolean = (edges.length as int32) > 0 && scale > 0.0 &&
		(det > EDGE_PARALLEL || det < -EDGE_PARALLEL);
	const inverseDet: float32 = extrudes ? 1.0 / det : 0.0;
	const worldPerDevice: float32 = extrudes ? 1.0 / scale : 0.0;
	const first: int32 = indices[indexOffset];
	written.length = 0;
	for (let k: int32 = indexOffset; k < upto; k++) {
		const at: int32 = indices[k] - first;
		if (at < (written.length as int32)) {
			repeatVertex(written[at]);
			continue;
		}
		const i: int32 = indices[k] * VERTEX_FLOATS;
		let lx: float32 = mesh[i];
		let ly: float32 = mesh[i + 1];
		let u: float32 = mesh[i + 2];
		let v: float32 = mesh[i + 3];
		let coverage: float32 = 1.0;
		const e: int32 = indices[k] * EDGE_FLOATS;
		if (extrudes && edges[e + EDGE_SHIFT] != 0.0) {
			const moved: EdgeMove = edgeMove(edges, e, world, inverseDet, worldPerDevice);
			lx = lx + moved.x;
			ly = ly + moved.y;
			u = u + edges[e + EDGE_UV] * moved.x + edges[e + EDGE_UV + 1] * moved.y;
			v = v + edges[e + EDGE_UV + 2] * moved.x + edges[e + EDGE_UV + 3] * moved.y;
			coverage = moved.coverage;
		}
		written.push(pushVertex(
			world.a * lx + world.c * ly + world.tx,
			world.b * lx + world.d * ly + world.ty,
			u,
			v,
			mesh[i + 4],
			mesh[i + 5],
			mesh[i + 6],
			mesh[i + 7] * alpha * coverage,
		));
	}
}
