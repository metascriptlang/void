import { Vec2 } from "../types";

export enum PathVerb {
	Move,
	Line,
	Quad,
	Cubic,
	Close,
}

export enum StrokeCap {
	Butt,
	Round,
	Square,
}

export enum StrokeJoin {
	Miter,
	Round,
	Bevel,
}

export interface StrokeStyle {
	width: float32;
	cap: StrokeCap;
	join: StrokeJoin;
	miterLimit: float32;
	dashes: float32[];
	dashOffset: float32;
}

export function solidLine(this typeof StrokeStyle, width: float32): StrokeStyle {
	return { width: width, cap: StrokeCap.Butt, join: StrokeJoin.Miter, miterLimit: 4.0, dashes: [], dashOffset: 0.0 };
}

// A path in one space: each verb takes its points from `pts` in order (Move and Line one, Quad
// two, Cubic three, Close none).
export interface Path {
	verbs: int32[];
	pts: Vec2[];
}

export interface Loops {
	points: Vec2[];
	loopEnds: int32[];
}

export function strokeRefuse(what: string): never {
	console.log(`void2d: stroke: ${what}`);
	unreachable;
}

export function pointCount(verb: int32): int32 {
	if (verb == PathVerb.Close as int32) { return 0; }
	if (verb == PathVerb.Quad as int32) { return 2; }
	if (verb == PathVerb.Cubic as int32) { return 3; }
	return 1;
}
