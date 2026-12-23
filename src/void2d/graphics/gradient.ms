import { NodeRef, GraphicsMesh } from "../node";
import { Vec2, Color, vec2, rgba } from "../types";
import { GradientSpace } from "../gradient";
import { GRADIENT_RAMP_FLOATS } from "../displayList";
import { sinf, cosf } from "../../math/mat4";
import { FillRule, DEFAULT_FILL_RULE } from "../fillTessellator";
import { GraphicsOpKind, appendOp } from "./records";
import { meshOf, UvMap, NO_UV } from "./mesh";
import { DEGENERATE_LEN, EdgeLimit, contourFill, outlineFill } from "./contour";
import { fanTris, circleSegs, ellipsePoints, rectPoints, RECT_TRIS } from "./points";

const white: Color = rgba(1.0, 1.0, 1.0, 1.0);

export function fillContoursRampInto(
	target: GraphicsMesh, pts: Vec2[], loopEnds: int32[], rule: FillRule, map: UvMap,
	kind: GraphicsOpKind, count: int32, focal: Vec2, ramp: Readonly<Span<float32>>,
): void {
	const start: int32 = (target.mesh.length as int32) / 8;
	outlineFill(target, false, pts, loopEnds, rule, map, white);
	const vertices: int32 = (target.mesh.length as int32) / 8 - start;
	if (vertices == 0) { return; }
	const rampIndex: int32 = (target.ramps.length as int32) / GRADIENT_RAMP_FLOATS;
	for (const f of ramp) { target.ramps.push(f); }
	appendOp(target, kind, start, vertices, GradientSpace.Srgb, true, -1.0, white, white, white,
		count as float32, focal.x, focal.y, rampIndex as float32);
}

export function fillGradientPolygonStops(
	this g: NodeRef,
	pts: Vec2[],
	c0: Color,
	cMiddle: Color,
	c1: Color,
	middle: float32,
	angle: float32,
	space: GradientSpace,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillGradientPolygonStops");
	const m: int32 = pts.length as int32;
	if (m < 3) { return g; }
	const ax: float32 = cosf(angle);
	const ay: float32 = sinf(angle);
	let minP: float32 = pts[0].x * ax + pts[0].y * ay;
	let maxP: float32 = minP;
	for (let i: int32 = 1; i < m; i++) {
		const pp: float32 = pts[i].x * ax + pts[i].y * ay;
		if (pp < minP) { minP = pp; }
		if (pp > maxP) { maxP = pp; }
	}
	const span: float32 = maxP - minP;
	let map: UvMap = NO_UV;
	if (span > DEGENERATE_LEN) {
		map = { ux: ax / span, uy: ay / span, uc: -minP / span, vx: 0.0, vy: 0.0, vc: 0.0 };
	}
	const start: int32 = (target.mesh.length as int32) / 8;
	outlineFill(target, false, pts, [m], rule, map, white);
	const count: int32 = (target.mesh.length as int32) / 8 - start;
	if (count > 0) {
		appendOp(target, GraphicsOpKind.LinearGradient, start, count, space, true, middle,
			c0, cMiddle, c1, 0.0, 0.0, 0.0, 0.0);
	}
	return g;
}

export function fillGradientPolygon(
	this g: NodeRef,
	pts: Vec2[],
	c0: Color,
	c1: Color,
	angle: float32,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	return g.fillGradientPolygonStops(pts, c0, c1, c1, -1.0, angle, GradientSpace.Srgb, rule);
}
export function fillGradientPolygonOklab(
	this g: NodeRef,
	pts: Vec2[],
	c0: Color,
	c1: Color,
	angle: float32,
	rule: FillRule = DEFAULT_FILL_RULE,
): NodeRef {
	return g.fillGradientPolygonStops(pts, c0, c1, c1, -1.0, angle, GradientSpace.Oklab, rule);
}

export function fillGradientRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	c0: Color,
	c1: Color,
	angle: float32,
): NodeRef {
	const pts: Vec2[] = [vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h)];
	return g.fillGradientPolygon(pts, c0, c1, angle);
}

export function fillGradientRectOklab(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	c0: Color,
	c1: Color,
	angle: float32,
): NodeRef {
	const pts: Vec2[] = [vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h)];
	return g.fillGradientPolygonStops(pts, c0, c1, c1, -1.0, angle, GradientSpace.Oklab);
}

export function fillGradientRectStops(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	c0: Color,
	cMiddle: Color,
	c1: Color,
	middle: float32,
	angle: float32,
	space: GradientSpace,
): NodeRef {
	const pts: Vec2[] = [vec2(x, y), vec2(x + w, y), vec2(x + w, y + h), vec2(x, y + h)];
	return g.fillGradientPolygonStops(pts, c0, cMiddle, c1, middle, angle, space);
}

export function fillRadialGradientStops(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	c0: Color,
	cMiddle: Color,
	c1: Color,
	middle: float32,
	space: GradientSpace,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillRadialGradientStops");
	if (r <= 0.0) { return g; }
	const seg: int32 = circleSegs(r);
	const map: UvMap = { ux: 1.0 / r, uy: 0.0, uc: -cx / r, vx: 0.0, vy: 1.0 / r, vc: -cy / r };
	const start: int32 = (target.mesh.length as int32) / 8;
	contourFill(target, false, ellipsePoints(cx, cy, r, r, seg), [seg], fanTris(seg), map, white,
		EdgeLimit.Convex);
	const count: int32 = (target.mesh.length as int32) / 8 - start;
	appendOp(target, GraphicsOpKind.RadialGradient, start, count, space, true, middle,
		c0, cMiddle, c1, 0.0, 0.0, 0.0, 0.0);
	return g;
}

export function fillRadialGradient(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	cInner: Color,
	cOuter: Color,
): NodeRef {
	return g.fillRadialGradientStops(cx, cy, r, cInner, cOuter, cOuter, -1.0, GradientSpace.Srgb);
}

export function fillRadialGradientOklab(
	this g: NodeRef,
	cx: float32,
	cy: float32,
	r: float32,
	cInner: Color,
	cOuter: Color,
): NodeRef {
	return g.fillRadialGradientStops(cx, cy, r, cInner, cOuter, cOuter, -1.0, GradientSpace.Oklab);
}

function fillPatternRect(
	g: NodeRef,
	kind: GraphicsOpKind,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	c0: Color,
	c1: Color,
	p0: float32,
	p1: float32,
): NodeRef {
	const target: GraphicsMesh = meshOf(g, "fillPatternRect");
	const map: UvMap = { ux: 1.0, uy: 0.0, uc: -x, vx: 0.0, vy: 1.0, vc: -y };
	const start: int32 = (target.mesh.length as int32) / 8;
	contourFill(target, false, rectPoints(x, y, w, h), [4], RECT_TRIS, map, white,
		EdgeLimit.Parallel);
	const count: int32 = (target.mesh.length as int32) / 8 - start;
	appendOp(target, kind, start, count, GradientSpace.Srgb, false, -1.0,
		c0, c1, c1, p0, p1, 0.0, 0.0);
	return g;
}

export function fillSlashRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	background: Color,
	stripe: Color,
	spacing: float32,
	width: float32,
): NodeRef {
	return fillPatternRect(g, GraphicsOpKind.SlashPattern, x, y, w, h,
		background, stripe, spacing, width);
}

export function fillCheckerRect(
	this g: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	a: Color,
	b: Color,
	cell: float32,
): NodeRef {
	return fillPatternRect(g, GraphicsOpKind.CheckerPattern, x, y, w, h,
		a, b, cell, 0.0);
}
