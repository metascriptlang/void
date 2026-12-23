import {
	CAP_BUTT,
	FILLRULE_NONZERO,
	JOIN_MITER,
	PAINT_NONE,
	PAINT_ORDER_FILL,
	PAINT_ORDER_MARKERS,
	PAINT_ORDER_STROKE,
	GradientStop,
	Path,
	Shape,
} from "../image";
import { Str } from "../text";

const MAX_ATTR: int32 = 128;
export const USER_SPACE: int32 = 0;
export const OBJECT_SPACE: int32 = 1;
export const PRESENCE_NONE: int32 = 0;
export const PRESENCE_COLOR: int32 = 1;
export const PRESENCE_URL: int32 = 2;

export struct Attr {
	name: Str;
	value: Str;
}

class Attrib {
	xform: float32[] = [1, 0, 0, 1, 0, 0];
	opacity: float32 = 1.0;
	fillOpacity: float32 = 1.0;
	strokeOpacity: float32 = 1.0;
	fillGradient: uint8[] = [];
	strokeGradient: uint8[] = [];
	strokeWidth: float32 = 1.0;
	strokeDashOffset: float32 = 0.0;
	strokeDashArray: float32[] = [0, 0, 0, 0, 0, 0, 0, 0];
	strokeDashCount: int32 = 0;
	strokeLineJoin: int32 = JOIN_MITER;
	strokeLineCap: int32 = CAP_BUTT;
	miterLimit: float32 = 4.0;
	fillRule: int32 = FILLRULE_NONZERO;
	fontSize: float32 = 0.0;
	stopOpacity: float32 = 1.0;
	stopOffset: float32 = 0.0;
	hasFill: int32 = PRESENCE_COLOR;
	hasStroke: int32 = PRESENCE_NONE;
	visible: boolean = true;
	paintOrder: int32 = 0;
}

function cloneAttrib(source: Attrib): Attrib {
	const a = new Attrib();
	a.xform = [...source.xform];
	a.opacity = source.opacity;
	a.fillOpacity = source.fillOpacity;
	a.strokeOpacity = source.strokeOpacity;
	a.fillGradient = source.fillGradient;
	a.strokeGradient = source.strokeGradient;
	a.strokeWidth = source.strokeWidth;
	a.strokeDashOffset = source.strokeDashOffset;
	a.strokeDashArray = [...source.strokeDashArray];
	a.strokeDashCount = source.strokeDashCount;
	a.strokeLineJoin = source.strokeLineJoin;
	a.strokeLineCap = source.strokeLineCap;
	a.miterLimit = source.miterLimit;
	a.fillRule = source.fillRule;
	a.fontSize = source.fontSize;
	a.stopOpacity = source.stopOpacity;
	a.stopOffset = source.stopOffset;
	a.hasFill = source.hasFill;
	a.hasStroke = source.hasStroke;
	a.visible = source.visible;
	a.paintOrder = source.paintOrder;
	return a;
}

export function encodePaintOrder(a: int32, b: int32, c: int32): int32 {
	return (a & 3) | ((b & 3) << 2) | ((c & 3) << 4);
}

export struct Coord {
	value: float32;
	units: int32;
}

export class GradientData {
	id: uint8[] = [];
	ref: uint8[] = [];
	kind: int32 = PAINT_NONE;
	coords: Coord[] = [];
	units: int32 = OBJECT_SPACE;
	xform: float32[] = [1, 0, 0, 1, 0, 0];
	stops: GradientStop[] = [];
}

export struct StyleDecl {
	className: Str;
	properties: Str;
}

export class Parser {
	attrs: Attrib[] = [];
	head: int32 = 0;
	pts: float32[] = [];
	npts: int32 = 0;
	plist: Path[] = [];
	shapes: Shape[] = [];
	styles: StyleDecl[] = [];
	gradients: GradientData[] = [];
	imageWidth: float32 = 0.0;
	imageHeight: float32 = 0.0;
	viewMinx: float32 = 0.0;
	viewMiny: float32 = 0.0;
	viewWidth: float32 = 0.0;
	viewHeight: float32 = 0.0;
	alignX: int32 = 0;
	alignY: int32 = 0;
	alignType: int32 = 0;
	dpi: float32 = 0.0;
	pathFlag: boolean = false;
	defsFlag: boolean = false;
	styleFlag: boolean = false;
	styleDepth: int32 = 0;
	refusal: string = "";
	source: uint8[] = [];
}

export function createParser(source: uint8[], dpi: float32): Parser {
	const p = new Parser();
	p.source = source;
	p.dpi = dpi;
	const first = new Attrib();
	first.paintOrder = encodePaintOrder(
		PAINT_ORDER_FILL,
		PAINT_ORDER_STROKE,
		PAINT_ORDER_MARKERS,
	);
	p.attrs.push(first);
	return p;
}

export function curAttr(p: Parser): Attrib {
	return p.attrs[p.head];
}

export function pushAttr(p: Parser): void {
	if (p.head < MAX_ATTR - 1) {
		const copy = cloneAttrib(p.attrs[p.head]);
		p.head += 1;
		if (p.head < (p.attrs.length as int32)) {
			p.attrs[p.head] = copy;
		} else {
			p.attrs.push(copy);
		}
	}
}

export function popAttr(p: Parser): void {
	if (p.head > 0) {
		p.head -= 1;
	}
}
