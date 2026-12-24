import { Vec2 } from "../types";
import { stop } from "../stop";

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
	return {
		width: width, cap: StrokeCap.Butt, join: StrokeJoin.Miter, miterLimit: 4.0, dashes: [],
		dashOffset: 0.0,
	};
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
	stop(`stroke: ${what}`);
}

@inline export function pointCount(verb: PathVerb): int32 {
	return match (verb) {
		PathVerb.Move => 1,
		PathVerb.Line => 1,
		PathVerb.Quad => 2,
		PathVerb.Cubic => 3,
		PathVerb.Close => 0,
	};
}

@inline export function drawsSegment(verb: PathVerb): boolean {
	return verb != PathVerb.Move && verb != PathVerb.Close;
}
