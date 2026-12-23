import { NodeRef, GraphicsMesh } from "../node";
import { Vec2, Color, Tile } from "../types";
import { FillRule, DEFAULT_FILL_RULE } from "../fillTessellator";
import { meshOf, UvMap, vtx } from "./mesh";
import { EdgeLimit, contourFill, outlineFill } from "./contour";
import { rectPoints, RECT_TRIS } from "./points";

// h2d.Graphics.drawTile — textured rect (tile mapped to the rect). Sets the node's view.
export function fillTexRect(
	this g: NodeRef,
	t: Tile,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillTexRect");
	target.source = t.source;
	target.alphaPremultiplied = t.alphaPremultiplied;
	if (w == 0.0 || h == 0.0) { return g; }
	const du: float32 = (t.u1 - t.u0) / w;
	const dv: float32 = (t.v1 - t.v0) / h;
	const map: UvMap = { ux: du, uy: 0.0, uc: t.u0 - x * du, vx: 0.0, vy: dv, vc: t.v0 - y * dv };
	contourFill(target, true, rectPoints(x, y, w, h), [4], RECT_TRIS, map, color,
		EdgeLimit.Parallel);
	return g;
}

// h2d.Graphics.beginTileFill — fill an arbitrary shape with a tile; UV maps the tile
// across the shape from (originX,originY) over (tileW,tileH) px (REPEAT sampler tiles it).
// One view per Graphics node: don't mix textured + solid fills on the same node.
export function fillTexPolygon(
	this g: NodeRef,
	t: Tile,
	pts: Vec2[],
	originX: float32,
	originY: float32,
	tileW: float32,
	tileH: float32,
	color: Color,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillTexPolygon");
	target.source = t.source;
	target.alphaPremultiplied = t.alphaPremultiplied;
	const du: float32 = (t.u1 - t.u0) / tileW;
	const dv: float32 = (t.v1 - t.v0) / tileH;
	const map: UvMap = {
		ux: du, uy: 0.0, uc: t.u0 - originX * du,
		vx: 0.0, vy: dv, vc: t.v0 - originY * dv,
	};
	outlineFill(target, true, pts, [pts.length as int32], rule, map, color);
	return g;
}

// Triangles three points at a time, each point with its own texture coordinate and colour,
// for meshes built elsewhere (particle trails). Sets the node's view; no edge fringe.
export function fillTexTriangles(
	this g: NodeRef, t: Tile, pts: Vec2[], uvs: Vec2[], colors: Color[],
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillTexTriangles");
	const n: int32 = pts.length as int32;
	if (n % 3 != 0 || (uvs.length as int32) != n || (colors.length as int32) != n) {
		console.log(
			`void2d: fillTexTriangles got ${n} points, ${uvs.length} uvs, ` +
			`${colors.length} colours; give one uv and colour per point, three points a triangle`,
		);
		unreachable;
	}
	target.source = t.source;
	target.alphaPremultiplied = t.alphaPremultiplied;
	for (let k: int32 = 0; k < n; k++) {
		vtx(target, pts[k].x, pts[k].y, uvs[k].x, uvs[k].y, colors[k]);
	}
	return g;
}
