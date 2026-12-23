import {
	PAINT_LINEAR_GRADIENT,
	PAINT_RADIAL_GRADIENT,
	Gradient,
	Paint,
} from "../image";
import {
	Str,
	atofFloat,
	ch,
	contains,
	eq,
	isSpace,
	numberEnd,
	numberItem,
} from "../text";
import {
	maxf,
	minf,
	xformInverse,
	xformMultiply,
	xformSetScale,
	xformSetTranslation,
} from "../xform";
import { Attr, Parser } from "./state";
import { UNITS_PX, convertToPixels, parseCoordinate } from "./coordinate";
import { copyBounds, growBounds } from "./outline";
import { copySix } from "./transform";
import { parseAttr } from "./attribute";

const ALIGN_MIN: int32 = 0;
const ALIGN_MID: int32 = 1;
const ALIGN_MAX: int32 = 2;
const ALIGN_NONE: int32 = 0;
const ALIGN_MEET: int32 = 1;
const ALIGN_SLICE: int32 = 2;

function skipViewBoxSeparators(x: Str, from: int32): int32 {
	let s = from;
	while (
		x.ch(s) != 0 &&
		(isSpace(x.ch(s)) || x.ch(s) == "%".code || x.ch(s) == ",".code)
	) {
		s += 1;
	}
	return s;
}

// Reads up to four numbers from a viewBox, stopping at the C's early return when it runs dry.
function parseViewBox(p: Parser, x: Str): void {
	let s: int32 = 0;
	let end = x.numberEnd(s);
	p.viewMinx = x.numberItem(s, end).atofFloat();
	s = end;
	s = skipViewBoxSeparators(x, s);
	if (x.ch(s) == 0) {
		return;
	}
	end = x.numberEnd(s);
	p.viewMiny = x.numberItem(s, end).atofFloat();
	s = end;
	s = skipViewBoxSeparators(x, s);
	if (x.ch(s) == 0) {
		return;
	}
	end = x.numberEnd(s);
	p.viewWidth = x.numberItem(s, end).atofFloat();
	s = end;
	s = skipViewBoxSeparators(x, s);
	if (x.ch(s) == 0) {
		return;
	}
	end = x.numberEnd(s);
	p.viewHeight = x.numberItem(s, end).atofFloat();
}

// nsvg__parseSVG: a viewBox that runs dry ends the whole attribute loop, as the C returns.
export function parseSvg(p: Parser, attrs: Attr[]): void {
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		const name = attrs[i].name;
		const value = attrs[i].value;
		if (!parseAttr(p, name, value)) {
			if (name.eq("width")) {
				p.imageWidth = parseCoordinate(p, value, 0.0, 0.0);
			} else if (name.eq("height")) {
				p.imageHeight = parseCoordinate(p, value, 0.0, 0.0);
			} else if (name.eq("viewBox")) {
				const before = p.viewHeight;
				const dryEnd = viewBoxRunsDry(value);
				parseViewBox(p, value);
				if (dryEnd) {
					return;
				}
				if (before != before) {
					return;
				}
			} else if (name.eq("preserveAspectRatio")) {
				if (value.contains("none")) {
					p.alignType = ALIGN_NONE;
				} else {
					if (value.contains("xMin")) {
						p.alignX = ALIGN_MIN;
					} else if (value.contains("xMid")) {
						p.alignX = ALIGN_MID;
					} else if (value.contains("xMax")) {
						p.alignX = ALIGN_MAX;
					}
					if (value.contains("yMin")) {
						p.alignY = ALIGN_MIN;
					} else if (value.contains("yMid")) {
						p.alignY = ALIGN_MID;
					} else if (value.contains("yMax")) {
						p.alignY = ALIGN_MAX;
					}
					p.alignType = ALIGN_MEET;
					if (value.contains("slice")) {
						p.alignType = ALIGN_SLICE;
					}
				}
			}
		}
	}
}

// Whether parseViewBox returns before its fourth number.
function viewBoxRunsDry(x: Str): boolean {
	let s: int32 = x.numberEnd(0);
	for (let k: int32 = 0; k < 3; k++) {
		s = skipViewBoxSeparators(x, s);
		if (x.ch(s) == 0) {
			return true;
		}
		s = x.numberEnd(s);
	}
	return false;
}

function imageBounds(p: Parser, bounds: float32[]): void {
	if (p.shapes.length == 0) {
		bounds[0] = 0.0;
		bounds[1] = 0.0;
		bounds[2] = 0.0;
		bounds[3] = 0.0;
		return;
	}
	copyBounds(bounds, p.shapes[0].bounds);
	for (let i: int32 = 1; i < (p.shapes.length as int32); i++) {
		growBounds(bounds, p.shapes[i].bounds);
	}
}

function viewAlign(content: float32, container: float32, kind: int32): float32 {
	const far: float32 = container - content;
	const mid: float32 = (container - content) * 0.5;
	const aligned: float32 = match (kind) {
		ALIGN_MIN => 0.0,ALIGN_MAX => far,_ => mid,
	};
	return aligned;
}

function scaleGradient(
	grad: Gradient,
	tx: float32,
	ty: float32,
	sx: float32,
	sy: float32,
): void {
	const t: float32[] = [0, 0, 0, 0, 0, 0];
	xformSetTranslation(t, tx, ty);
	xformMultiply(grad.xform, t);
	xformSetScale(t, sx, sy);
	xformMultiply(grad.xform, t);
}

function placeGradient(
	paint: Paint,
	tx: float32,
	ty: float32,
	sx: float32,
	sy: float32,
	t: float32[],
): void {
	const gradient = paint.gradient;
	if (
		(paint.kind == PAINT_LINEAR_GRADIENT ||
			paint.kind == PAINT_RADIAL_GRADIENT) &&
		gradient != null
	) {
		scaleGradient(gradient, tx, ty, sx, sy);
		copySix(t, gradient.xform);
		xformInverse(gradient.xform, t);
	}
}

export function scaleToViewbox(p: Parser): void {
	const bounds: float32[] = [0, 0, 0, 0];
	imageBounds(p, bounds);

	if (p.viewWidth == 0) {
		if (p.imageWidth > 0) {
			p.viewWidth = p.imageWidth;
		} else {
			p.viewMinx = bounds[0];
			p.viewWidth = bounds[2] - bounds[0];
		}
	}
	if (p.viewHeight == 0) {
		if (p.imageHeight > 0) {
			p.viewHeight = p.imageHeight;
		} else {
			p.viewMiny = bounds[1];
			p.viewHeight = bounds[3] - bounds[1];
		}
	}
	if (p.imageWidth == 0) {
		p.imageWidth = p.viewWidth;
	}
	if (p.imageHeight == 0) {
		p.imageHeight = p.viewHeight;
	}

	let tx: float32 = -p.viewMinx;
	let ty: float32 = -p.viewMiny;
	let sx: float32 = 0.0;
	let sy: float32 = 0.0;
	if (p.viewWidth > 0) {
		sx = p.imageWidth / p.viewWidth;
	}
	if (p.viewHeight > 0) {
		sy = p.imageHeight / p.viewHeight;
	}
	const us: float32 = 1.0 / convertToPixels(p, 1.0, UNITS_PX, 0.0, 1.0);

	if (p.alignType == ALIGN_MEET || p.alignType == ALIGN_SLICE) {
		sx = p.alignType == ALIGN_MEET ? minf(sx, sy) : maxf(sx, sy);
		sy = sx;
		tx = tx + viewAlign(p.viewWidth * sx, p.imageWidth, p.alignX) / sx;
		ty = ty + viewAlign(p.viewHeight * sy, p.imageHeight, p.alignY) / sy;
	}

	sx = sx * us;
	sy = sy * us;
	const avgs: float32 = (sx + sy) / 2.0;
	const t: float32[] = [0, 0, 0, 0, 0, 0];
	for (let k: int32 = 0; k < (p.shapes.length as int32); k++) {
		const shape = p.shapes[k];
		shape.bounds[0] = (shape.bounds[0] + tx) * sx;
		shape.bounds[1] = (shape.bounds[1] + ty) * sy;
		shape.bounds[2] = (shape.bounds[2] + tx) * sx;
		shape.bounds[3] = (shape.bounds[3] + ty) * sy;
		for (let m: int32 = 0; m < (shape.paths.length as int32); m++) {
			const path = shape.paths[m];
			path.bounds[0] = (path.bounds[0] + tx) * sx;
			path.bounds[1] = (path.bounds[1] + ty) * sy;
			path.bounds[2] = (path.bounds[2] + tx) * sx;
			path.bounds[3] = (path.bounds[3] + ty) * sy;
			for (let i: int32 = 0; i < path.npts; i++) {
				path.pts[i * 2] = (path.pts[i * 2] + tx) * sx;
				path.pts[i * 2 + 1] = (path.pts[i * 2 + 1] + ty) * sy;
			}
		}

		placeGradient(shape.fill, tx, ty, sx, sy, t);
		placeGradient(shape.stroke, tx, ty, sx, sy, t);

		shape.strokeWidth = shape.strokeWidth * avgs;
		shape.strokeDashOffset = shape.strokeDashOffset * avgs;
		for (let i: int32 = 0; i < shape.strokeDashCount; i++) {
			shape.strokeDashArray[i] = shape.strokeDashArray[i] * avgs;
		}
	}
}
