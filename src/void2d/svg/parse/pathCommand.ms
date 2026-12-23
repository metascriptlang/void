import { Parser } from "./state";
import { moveTo, lineTo, cubicBezTo } from "./outline";

export class Pen {
	cpx: float32 = 0.0;
	cpy: float32 = 0.0;
	cpx2: float32 = 0.0;
	cpy2: float32 = 0.0;
}

const CASE_BIT: int32 = 32;

export function lowerCase(cmd: int32): int32 {
	return cmd | CASE_BIT;
}

export function argsPerElement(cmd: int32): int32 {
	return match (lowerCase(cmd)) {
		"v".code => 1,
		"h".code => 1,
		"m".code => 2,
		"l".code => 2,
		"t".code => 2,
		"q".code => 4,
		"s".code => 4,
		"c".code => 6,
		"a".code => 7,
		"z".code => 0,
		_ => -1,
	};
}

export function pathMoveTo(p: Parser, pen: Pen, args: float32[], rel: boolean): void {
	if (rel) {
		pen.cpx = pen.cpx + args[0];
		pen.cpy = pen.cpy + args[1];
	} else {
		pen.cpx = args[0];
		pen.cpy = args[1];
	}
	moveTo(p, pen.cpx, pen.cpy);
}

export function pathLineTo(p: Parser, pen: Pen, args: float32[], rel: boolean): void {
	if (rel) {
		pen.cpx = pen.cpx + args[0];
		pen.cpy = pen.cpy + args[1];
	} else {
		pen.cpx = args[0];
		pen.cpy = args[1];
	}
	lineTo(p, pen.cpx, pen.cpy);
}

export function pathHLineTo(p: Parser, pen: Pen, args: float32[], rel: boolean): void {
	if (rel) {
		pen.cpx = pen.cpx + args[0];
	} else {
		pen.cpx = args[0];
	}
	lineTo(p, pen.cpx, pen.cpy);
}

export function pathVLineTo(p: Parser, pen: Pen, args: float32[], rel: boolean): void {
	if (rel) {
		pen.cpy = pen.cpy + args[0];
	} else {
		pen.cpy = args[0];
	}
	lineTo(p, pen.cpx, pen.cpy);
}

export function pathCubicBezTo(
	p: Parser,
	pen: Pen,
	args: float32[],
	rel: boolean,
): void {
	let x2: float32 = 0.0;
	let y2: float32 = 0.0;
	let cx1: float32 = 0.0;
	let cy1: float32 = 0.0;
	let cx2: float32 = 0.0;
	let cy2: float32 = 0.0;
	if (rel) {
		cx1 = pen.cpx + args[0];
		cy1 = pen.cpy + args[1];
		cx2 = pen.cpx + args[2];
		cy2 = pen.cpy + args[3];
		x2 = pen.cpx + args[4];
		y2 = pen.cpy + args[5];
	} else {
		cx1 = args[0];
		cy1 = args[1];
		cx2 = args[2];
		cy2 = args[3];
		x2 = args[4];
		y2 = args[5];
	}
	cubicBezTo(p, cx1, cy1, cx2, cy2, x2, y2);
	pen.cpx2 = cx2;
	pen.cpy2 = cy2;
	pen.cpx = x2;
	pen.cpy = y2;
}

export function pathCubicBezShortTo(
	p: Parser,
	pen: Pen,
	args: float32[],
	rel: boolean,
): void {
	const x1 = pen.cpx;
	const y1 = pen.cpy;
	let x2: float32 = 0.0;
	let y2: float32 = 0.0;
	let cx2: float32 = 0.0;
	let cy2: float32 = 0.0;
	if (rel) {
		cx2 = pen.cpx + args[0];
		cy2 = pen.cpy + args[1];
		x2 = pen.cpx + args[2];
		y2 = pen.cpy + args[3];
	} else {
		cx2 = args[0];
		cy2 = args[1];
		x2 = args[2];
		y2 = args[3];
	}
	const cx1: float32 = 2 * x1 - pen.cpx2;
	const cy1: float32 = 2 * y1 - pen.cpy2;
	cubicBezTo(p, cx1, cy1, cx2, cy2, x2, y2);
	pen.cpx2 = cx2;
	pen.cpy2 = cy2;
	pen.cpx = x2;
	pen.cpy = y2;
}

function quadToCubic(
	p: Parser,
	x1: float32,
	y1: float32,
	cx: float32,
	cy: float32,
	x2: float32,
	y2: float32,
): void {
	const cx1: float32 = x1 + (2.0 / 3.0) * (cx - x1);
	const cy1: float32 = y1 + (2.0 / 3.0) * (cy - y1);
	const cx2: float32 = x2 + (2.0 / 3.0) * (cx - x2);
	const cy2: float32 = y2 + (2.0 / 3.0) * (cy - y2);
	cubicBezTo(p, cx1, cy1, cx2, cy2, x2, y2);
}

export function pathQuadBezTo(
	p: Parser,
	pen: Pen,
	args: float32[],
	rel: boolean,
): void {
	const x1 = pen.cpx;
	const y1 = pen.cpy;
	let cx: float32 = 0.0;
	let cy: float32 = 0.0;
	let x2: float32 = 0.0;
	let y2: float32 = 0.0;
	if (rel) {
		cx = pen.cpx + args[0];
		cy = pen.cpy + args[1];
		x2 = pen.cpx + args[2];
		y2 = pen.cpy + args[3];
	} else {
		cx = args[0];
		cy = args[1];
		x2 = args[2];
		y2 = args[3];
	}
	quadToCubic(p, x1, y1, cx, cy, x2, y2);
	pen.cpx2 = cx;
	pen.cpy2 = cy;
	pen.cpx = x2;
	pen.cpy = y2;
}

export function pathQuadBezShortTo(
	p: Parser,
	pen: Pen,
	args: float32[],
	rel: boolean,
): void {
	const x1 = pen.cpx;
	const y1 = pen.cpy;
	let x2: float32 = 0.0;
	let y2: float32 = 0.0;
	if (rel) {
		x2 = pen.cpx + args[0];
		y2 = pen.cpy + args[1];
	} else {
		x2 = args[0];
		y2 = args[1];
	}
	const cx: float32 = 2 * x1 - pen.cpx2;
	const cy: float32 = 2 * y1 - pen.cpy2;
	quadToCubic(p, x1, y1, cx, cy, x2, y2);
	pen.cpx2 = cx;
	pen.cpy2 = cy;
	pen.cpx = x2;
	pen.cpy = y2;
}
