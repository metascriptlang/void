import { Gradient, GradientStop, Paint, PaintKind, Shape } from "../image";
import { eq, floatToByte, sub } from "../text";
import {
	curveBounds,
	xformInverse,
	xformMultiply,
	xformPointX,
	xformPointY,
} from "../xform";
import {
	Attr,
	CoordUnits,
	GradientData,
	GradientUnits,
	Parser,
	curAttr,
} from "./state";
import {
	convertToPixels,
	diagonalLength,
	parseCoordinateRaw,
} from "./coordinate";
import { copyBounds, growBounds } from "./outline";
import { parseTransform } from "./transform";
import { ID_BYTES, bytesOf } from "./styleValue";
import { parseAttr } from "./attribute";

const COORD_SLOTS: int32 = 5;

function bytesEqual(a: uint8[], b: uint8[]): boolean {
	if (a.length != b.length) {
		return false;
	}
	for (let i: int32 = 0; i < (a.length as int32); i++) {
		if (a[i] != b[i]) {
			return false;
		}
	}
	return true;
}

function findGradientData(p: Parser, id: uint8[]): GradientData | null {
	if (id.length == 0) {
		return null;
	}
	for (let i = (p.gradients.length as int32) - 1; i >= 0; i--) {
		if (bytesEqual(p.gradients[i].id, id)) {
			return p.gradients[i];
		}
	}
	return null;
}

function createGradient(
	p: Parser,
	id: uint8[],
	localBounds: float32[],
	xform: float32[],
): Gradient | null {
	const data = findGradientData(p, id);
	if (data == null) {
		return null;
	}
	let ref: GradientData | null = data;
	let stops: GradientStop[] | null = null;
	let refIter: int32 = 0;
	while (ref != null) {
		if (stops == null && ref.stops.length > 0) {
			stops = ref.stops;
			break;
		}
		const nextRef = findGradientData(p, ref.ref);
		if (nextRef == ref) {
			break;
		}
		ref = nextRef;
		refIter += 1;
		if (refIter > 32) {
			break;
		}
	}
	if (stops == null) {
		return null;
	}

	let ox: float32 = 0.0;
	let oy: float32 = 0.0;
	let sw: float32 = 0.0;
	let sh: float32 = 0.0;
	if (data.units == GradientUnits.ObjectSpace) {
		ox = localBounds[0];
		oy = localBounds[1];
		sw = localBounds[2] - localBounds[0];
		sh = localBounds[3] - localBounds[1];
	} else {
		ox = p.viewMinx;
		oy = p.viewMiny;
		sw = p.viewWidth;
		sh = p.viewHeight;
	}
	const sl = diagonalLength(sw, sh);

	const grad = new Gradient();
	const c = data.coords;
	if (data.kind == PaintKind.LinearGradient) {
		const x1 = convertToPixels(p, c[0].value, c[0].units, ox, sw);
		const y1 = convertToPixels(p, c[1].value, c[1].units, oy, sh);
		const x2 = convertToPixels(p, c[2].value, c[2].units, ox, sw);
		const y2 = convertToPixels(p, c[3].value, c[3].units, oy, sh);
		const dx: float32 = x2 - x1;
		const dy: float32 = y2 - y1;
		grad.xform[0] = dy;
		grad.xform[1] = -dx;
		grad.xform[2] = dx;
		grad.xform[3] = dy;
		grad.xform[4] = x1;
		grad.xform[5] = y1;
	} else {
		const cx = convertToPixels(p, c[0].value, c[0].units, ox, sw);
		const cy = convertToPixels(p, c[1].value, c[1].units, oy, sh);
		const r = convertToPixels(p, c[2].value, c[2].units, 0.0, sl);
		grad.xform[0] = r;
		grad.xform[1] = 0.0;
		grad.xform[2] = 0.0;
		grad.xform[3] = r;
		grad.xform[4] = cx;
		grad.xform[5] = cy;
	}
	xformMultiply(grad.xform, data.xform);
	xformMultiply(grad.xform, xform);
	for (let i: int32 = 0; i < (stops.length as int32); i++) {
		const stop = new GradientStop();
		stop.alpha = stops[i].alpha;
		stop.offset = stops[i].offset;
		grad.stops.push(stop);
	}
	return grad;
}

// nsvg__getLocalBounds: a shape with no curve leaves `bounds` as the caller set it.
function getLocalBounds(
	bounds: float32[],
	shape: Shape,
	xform: float32[],
): void {
	const curve: float32[] = [0, 0, 0, 0, 0, 0, 0, 0];
	const box: float32[] = [0, 0, 0, 0];
	let first = true;
	for (let k: int32 = 0; k < (shape.paths.length as int32); k++) {
		const path = shape.paths[k];
		curve[0] = xformPointX(path.pts[0], path.pts[1], xform);
		curve[1] = xformPointY(path.pts[0], path.pts[1], xform);
		for (let i: int32 = 0; i < path.npts - 1; i += 3) {
			const a = path.pts[(i + 1) * 2];
			const b = path.pts[(i + 1) * 2 + 1];
			curve[2] = xformPointX(a, b, xform);
			curve[3] = xformPointY(a, b, xform);
			const c = path.pts[(i + 2) * 2];
			const d = path.pts[(i + 2) * 2 + 1];
			curve[4] = xformPointX(c, d, xform);
			curve[5] = xformPointY(c, d, xform);
			const e = path.pts[(i + 3) * 2];
			const f = path.pts[(i + 3) * 2 + 1];
			curve[6] = xformPointX(e, f, xform);
			curve[7] = xformPointY(e, f, xform);
			curveBounds(box, curve, 0);
			if (first) {
				copyBounds(bounds, box);
				first = false;
			} else {
				growBounds(bounds, box);
			}
			curve[0] = curve[6];
			curve[1] = curve[7];
		}
	}
}

export function newGradient(p: Parser, attrs: Attr[], kind: PaintKind): void {
	const grad = new GradientData();
	grad.kind = kind;
	for (let i: int32 = 0; i < COORD_SLOTS; i++) {
		grad.coords.push({ value: 0.0, units: CoordUnits.User });
	}
	if (kind == PaintKind.LinearGradient) {
		grad.coords[0] = { value: 0.0, units: CoordUnits.Percent };
		grad.coords[1] = { value: 0.0, units: CoordUnits.Percent };
		grad.coords[2] = { value: 100.0, units: CoordUnits.Percent };
		grad.coords[3] = { value: 0.0, units: CoordUnits.Percent };
	} else if (kind == PaintKind.RadialGradient) {
		grad.coords[0] = { value: 50.0, units: CoordUnits.Percent };
		grad.coords[1] = { value: 50.0, units: CoordUnits.Percent };
		grad.coords[2] = { value: 50.0, units: CoordUnits.Percent };
	}
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		const name = attrs[i].name;
		const value = attrs[i].value;
		if (name.eq("id")) {
			grad.id = bytesOf(value, ID_BYTES);
		} else if (!parseAttr(p, name, value)) {
			if (name.eq("gradientUnits")) {
				grad.units = value.eq("objectBoundingBox")
					? GradientUnits.ObjectSpace
					: GradientUnits.UserSpace;
			} else if (name.eq("gradientTransform")) {
				parseTransform(grad.xform, value);
			} else if (name.eq("cx") || name.eq("x1")) {
				grad.coords[0] = parseCoordinateRaw(value);
			} else if (name.eq("cy") || name.eq("y1")) {
				grad.coords[1] = parseCoordinateRaw(value);
			} else if (name.eq("r") || name.eq("x2")) {
				grad.coords[2] = parseCoordinateRaw(value);
			} else if (name.eq("fx") || name.eq("y2")) {
				grad.coords[3] = parseCoordinateRaw(value);
			} else if (name.eq("fy")) {
				grad.coords[4] = parseCoordinateRaw(value);
			} else if (name.eq("xlink:href")) {
				grad.ref = bytesOf(value.sub(1, value.e - value.s), 62);
			}
		}
	}
	p.gradients.push(grad);
}

export function parseGradientStop(p: Parser, attrs: Attr[]): void {
	const cur = curAttr(p);
	cur.stopOffset = 0.0;
	cur.stopOpacity = 1.0;
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		parseAttr(p, attrs[i].name, attrs[i].value);
	}
	if (p.gradients.length == 0) {
		return;
	}
	const grad = p.gradients[(p.gradients.length as int32) - 1];
	const stop = new GradientStop();
	const scaled: float32 = cur.stopOpacity * 255;
	stop.alpha = floatToByte(scaled);
	stop.offset = cur.stopOffset;
	let idx = grad.stops.length as int32;
	for (let i: int32 = 0; i < (grad.stops.length as int32); i++) {
		if (cur.stopOffset < grad.stops[i].offset) {
			idx = i;
			break;
		}
	}
	grad.stops.splice(idx, 0, stop);
}

export function createGradients(p: Parser): void {
	for (let k: int32 = 0; k < (p.shapes.length as int32); k++) {
		const shape = p.shapes[k];
		resolveGradient(p, shape, shape.fill, shape.fillGradient);
		resolveGradient(p, shape, shape.stroke, shape.strokeGradient);
	}
}

function resolveGradient(
	p: Parser,
	shape: Shape,
	paint: Paint,
	id: uint8[],
): void {
	if (paint.kind != PaintKind.Undefined) {
		return;
	}
	if (id.length > 0) {
		const inv: float32[] = [0, 0, 0, 0, 0, 0];
		const localBounds: float32[] = [0, 0, 0, 0];
		xformInverse(inv, shape.xform);
		getLocalBounds(localBounds, shape, inv);
		const grad = createGradient(p, id, localBounds, shape.xform);
		if (grad != null) {
			paint.gradient = grad;
			paint.kind = gradientKindOf(p, id);
		}
	}
	if (paint.kind == PaintKind.Undefined) {
		paint.kind = PaintKind.None;
	}
}

function gradientKindOf(p: Parser, id: uint8[]): PaintKind {
	const data = findGradientData(p, id);
	if (data == null) {
		throw new Error(
			"void2d svg: a gradient was built for an id that names none",
		);
	}
	return data.kind;
}
