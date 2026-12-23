import {
	PAINT_COLOR,
	PAINT_NONE,
	PAINT_UNDEF,
	Paint,
	Path,
	Shape,
} from "../image";
import { floatToByte } from "../text";
import {
	curveBounds,
	maxf,
	minf,
	sqrtf,
	xformPointX,
	xformPointY,
} from "../xform";
import {
	PRESENCE_NONE,
	PRESENCE_COLOR,
	PRESENCE_URL,
	Parser,
	curAttr,
} from "./state";

export function resetPath(p: Parser): void {
	p.npts = 0;
}

function addPoint(p: Parser, x: float32, y: float32): void {
	const k = p.npts * 2;
	if (k + 2 > (p.pts.length as int32)) {
		p.pts.push(x);
		p.pts.push(y);
	} else {
		p.pts[k] = x;
		p.pts[k + 1] = y;
	}
	p.npts += 1;
}

export function moveTo(p: Parser, x: float32, y: float32): void {
	if (p.npts > 0) {
		p.pts[(p.npts - 1) * 2] = x;
		p.pts[(p.npts - 1) * 2 + 1] = y;
	} else {
		addPoint(p, x, y);
	}
}

export function lineTo(p: Parser, x: float32, y: float32): void {
	if (p.npts > 0) {
		const px = p.pts[(p.npts - 1) * 2];
		const py = p.pts[(p.npts - 1) * 2 + 1];
		const dx: float32 = x - px;
		const dy: float32 = y - py;
		const ax: float32 = px + dx / 3.0;
		const ay: float32 = py + dy / 3.0;
		const bx: float32 = x - dx / 3.0;
		const by: float32 = y - dy / 3.0;
		addPoint(p, ax, ay);
		addPoint(p, bx, by);
		addPoint(p, x, y);
	}
}

export function cubicBezTo(
	p: Parser,
	cpx1: float32,
	cpy1: float32,
	cpx2: float32,
	cpy2: float32,
	x: float32,
	y: float32,
): void {
	if (p.npts > 0) {
		addPoint(p, cpx1, cpy1);
		addPoint(p, cpx2, cpy2);
		addPoint(p, x, y);
	}
}

function getAverageScale(t: float32[]): float32 {
	const sxSq: float32 = t[0] * t[0] + t[2] * t[2];
	const sySq: float32 = t[1] * t[1] + t[3] * t[3];
	const sx: float32 = sqrtf(sxSq);
	const sy: float32 = sqrtf(sySq);
	const average: float32 = (sx + sy) * 0.5;
	return average;
}

export function copyBounds(target: float32[], source: float32[]): void {
	for (let i: int32 = 0; i < 4; i++) {
		target[i] = source[i];
	}
}

export function growBounds(bounds: float32[], box: float32[]): void {
	bounds[0] = minf(bounds[0], box[0]);
	bounds[1] = minf(bounds[1], box[1]);
	bounds[2] = maxf(bounds[2], box[2]);
	bounds[3] = maxf(bounds[3], box[3]);
}

function setPaint(paint: Paint, has: int32, opacity: float32): void {
	match (has) {
		PRESENCE_NONE => {
			paint.kind = PAINT_NONE;
		},
		PRESENCE_COLOR => {
			paint.kind = PAINT_COLOR;
			const scaled: float32 = opacity * 255;
			paint.alpha = floatToByte(scaled);
		},
		PRESENCE_URL => {
			paint.kind = PAINT_UNDEF;
		},
		_ => {
			throw new Error(
				`void2d svg: paint presence ${has} is not none, colour or url`,
			);
		},
	};
}

export function addShape(p: Parser): void {
	const attr = curAttr(p);
	if (p.plist.length == 0) {
		return;
	}
	const shape = new Shape();
	shape.fillGradient = attr.fillGradient;
	shape.strokeGradient = attr.strokeGradient;
	shape.xform = [...attr.xform];
	const scale = getAverageScale(attr.xform);
	shape.strokeWidth = attr.strokeWidth * scale;
	shape.strokeDashOffset = attr.strokeDashOffset * scale;
	shape.strokeDashCount = attr.strokeDashCount;
	for (let i: int32 = 0; i < attr.strokeDashCount; i++) {
		shape.strokeDashArray[i] = attr.strokeDashArray[i] * scale;
	}
	shape.strokeLineJoin = attr.strokeLineJoin;
	shape.strokeLineCap = attr.strokeLineCap;
	shape.miterLimit = attr.miterLimit;
	shape.fillRule = attr.fillRule;
	shape.opacity = attr.opacity;
	shape.paintOrder = attr.paintOrder;

	for (let i = (p.plist.length as int32) - 1; i >= 0; i--) {
		shape.paths.push(p.plist[i]);
	}
	p.plist = [];

	copyBounds(shape.bounds, shape.paths[0].bounds);
	for (let i: int32 = 1; i < (shape.paths.length as int32); i++) {
		growBounds(shape.bounds, shape.paths[i].bounds);
	}

	setPaint(shape.fill, attr.hasFill, attr.fillOpacity);
	setPaint(shape.stroke, attr.hasStroke, attr.strokeOpacity);
	shape.visible = attr.visible;
	p.shapes.push(shape);
}

export function addPath(p: Parser, closed: boolean): void {
	const attr = curAttr(p);
	if (p.npts < 4) {
		return;
	}
	if (closed) {
		lineTo(p, p.pts[0], p.pts[1]);
	}
	if (p.npts % 3 != 1) {
		return;
	}

	const path = new Path();
	path.closed = closed;
	path.npts = p.npts;
	for (let i: int32 = 0; i < p.npts; i++) {
		path.pts.push(xformPointX(p.pts[i * 2], p.pts[i * 2 + 1], attr.xform));
		path.pts.push(xformPointY(p.pts[i * 2], p.pts[i * 2 + 1], attr.xform));
	}
	const box: float32[] = [0, 0, 0, 0];
	for (let i: int32 = 0; i < path.npts - 1; i += 3) {
		curveBounds(box, path.pts, i * 2);
		if (i == 0) {
			copyBounds(path.bounds, box);
		} else {
			growBounds(path.bounds, box);
		}
	}
	p.plist.push(path);
}
