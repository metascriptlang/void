import { NodeRef, GraphicsMesh } from "../node";
import { Vec2, Color, vec2 } from "../types";
import { sinf, cosf } from "../../math/mat4";
import { FillRule, DEFAULT_FILL_RULE } from "../fillTessellator";
import { meshOf, NO_UV } from "./mesh";
import { EdgeLimit, contourFill, outlineFill } from "./contour";
import {
	TAU, fanTris, arcSegs, circleSegs, cornerArc, ellipsePoints, rectPoints, RECT_TRIS, isFullTurn,
} from "./points";

export function fillTriangle(this g: NodeRef, a: Vec2, b: Vec2, c: Vec2, color: Color): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillTriangle");
	contourFill(target, true, [a, b, c], [3], [0, 1, 2], NO_UV, color, EdgeLimit.Convex);
	return g;
}

export function fillRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillRect");
	contourFill(target, true, rectPoints(x, y, w, h), [4], RECT_TRIS, NO_UV, color,
		EdgeLimit.Parallel);
	return g;
}

export function fillConvex(this g: NodeRef, pts: Vec2[], color: Color): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillConvex");
	const m: int32 = pts.length as int32;
	contourFill(target, true, pts, [m], fanTris(m), NO_UV, color, EdgeLimit.Convex);
	return g;
}

// h2d.Graphics arbitrary solid fill (convex shapes can use the cheaper fillConvex fan).
export function fillPolygon(
	this g: NodeRef,
	pts: Vec2[],
	color: Color,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillPolygon");
	outlineFill(target, true, pts, [pts.length as int32], rule, NO_UV, color);
	return g;
}

export function fillContours(
	this g: NodeRef,
	pts: Vec2[],
	loopEnds: int32[],
	color: Color,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillContours");
	outlineFill(target, true, pts, loopEnds, rule, NO_UV, color);
	return g;
}

export function fillContoursInto(
	target: GraphicsMesh, pts: Vec2[], loopEnds: int32[], color: Color, rule: FillRule,
): void {
	outlineFill(target, true, pts, loopEnds, rule, NO_UV, color);
}

export function fillCircle(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillCircle");
	const seg: int32 = circleSegs(r);
	contourFill(target, true, ellipsePoints(cx, cy, r, r, seg), [seg], fanTris(seg), NO_UV, color,
		EdgeLimit.Convex);
	return g;
}

// h2d.Graphics.drawRoundedRect — convex perimeter (4 corner arcs + edges) → fan fill.
export function fillRoundedRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	radius: float32,
	color: Color,
): NodeRef {
	const maxR: float32 = (w < h ? w : h) * 0.5;
	let r: float32 = radius;
	if (r > maxR) { r = maxR; }
	if (r <= 0.0) { return g.fillRect(x, y, w, h, color); }
	const seg: int32 = arcSegs(r, TAU * 0.25);
	const pts: Vec2[] = [];
	cornerArc(pts, x + r,     y + r,     r, TAU * 0.5,  seg);
	cornerArc(pts, x + w - r, y + r,     r, TAU * 0.75, seg);
	cornerArc(pts, x + w - r, y + h - r, r, 0.0,        seg);
	cornerArc(pts, x + r,     y + h - r, r, TAU * 0.25, seg);
	return g.fillConvex(pts, color);
}

// h2d.Graphics.drawEllipse — fan from centre with independent x/y radii.
export function fillEllipse(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	rx: float32,
	ry: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillEllipse");
	const seg: int32 = arcSegs(rx > ry ? rx : ry, TAU);
	const pts: Vec2[] = ellipsePoints(cx, cy, rx, ry, seg);
	contourFill(target, true, pts, [seg], fanTris(seg), NO_UV, color, EdgeLimit.Convex);
	return g;
}

// h2d.Graphics.drawPie — fan slice over [angleStart, angleStart+angleLength] (radians).
export function fillPie(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	angleStart: float32,
	angleLength: float32,
	color: Color,
): NodeRef {
	if (isFullTurn(angleLength)) { return g.fillCircle(cx, cy, r, color); }
	const target: GraphicsMesh = meshOf(g, "fillPie");
	if (angleLength == 0.0) { return g; }
	const seg: int32 = arcSegs(r, angleLength);
	const step: float32 = angleLength / (seg as float32);
	const pts: Vec2[] = [vec2(cx, cy)];
	for (let i: int32 = 0; i <= seg; i++) {
		const a: float32 = angleStart + step * (i as float32);
		pts.push(vec2(cx + cosf(a) * r, cy + sinf(a) * r));
	}
	contourFill(target, true, pts, [seg + 2], fanTris(seg + 2), NO_UV, color, EdgeLimit.Convex);
	return g;
}

// h2d.Graphics.drawPieInner — annular sector (ring slice) between innerR and outerR.
export function fillRing(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	outerR: float32,
	innerR: float32,
	angleStart: float32,
	angleLength: float32,
	color: Color,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillRing");
	const full: boolean = isFullTurn(angleLength);
	const sweep: float32 = full ? TAU : angleLength;
	const seg: int32 = arcSegs(outerR, sweep);
	const step: float32 = sweep / (seg as float32);
	const rim: int32 = full ? seg : seg + 1;
	const pts: Vec2[] = [];
	for (let i: int32 = 0; i < rim; i++) {
		const a: float32 = angleStart + step * (i as float32);
		pts.push(vec2(cx + cosf(a) * outerR, cy + sinf(a) * outerR));
	}
	for (let i: int32 = rim - 1; i >= 0; i--) {
		const a: float32 = angleStart + step * (i as float32);
		pts.push(vec2(cx + cosf(a) * innerR, cy + sinf(a) * innerR));
	}
	const tris: int32[] = [];
	for (let i: int32 = 0; i < seg; i++) {
		const next: int32 = (i + 1) % rim;
		const inner: int32 = rim + (rim - 1 - i);
		const innerNext: int32 = rim + (rim - 1 - next);
		tris.push(inner);
		tris.push(i);
		tris.push(next);
		tris.push(inner);
		tris.push(next);
		tris.push(innerNext);
	}
	const loops: int32[] = full ? [rim, rim * 2] : [rim * 2];
	contourFill(target, true, pts, loops, tris, NO_UV, color, EdgeLimit.Ring);
	return g;
}
