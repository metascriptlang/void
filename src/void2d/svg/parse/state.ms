import {
	FillRule,
	LineCap,
	LineJoin,
	PaintKind,
	PaintOrder,
	GradientStop,
	Path,
	Shape,
} from "../image";
import { Str } from "../text";

const MAX_ATTR: int32 = 128;

export enum GradientUnits {
	UserSpace,
	ObjectSpace,
}

// What a fill or stroke attribute names: nsvg__Attrib's hasFill and hasStroke.
export enum PaintSource {
	None,
	Color,
	Url,
}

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
	strokeLineJoin: LineJoin = LineJoin.Miter;
	strokeLineCap: LineCap = LineCap.Butt;
	miterLimit: float32 = 4.0;
	fillRule: FillRule = FillRule.NonZero;
	fontSize: float32 = 0.0;
	stopOpacity: float32 = 1.0;
	stopOffset: float32 = 0.0;
	hasFill: PaintSource = PaintSource.Color;
	hasStroke: PaintSource = PaintSource.None;
	visible: boolean = true;
	paintOrder: int32 = 0;
}

function cloneAttrib(source: Attrib): Attrib {
	return {
		...source,
		xform: [...source.xform],
		strokeDashArray: [...source.strokeDashArray],
	};
}

export function encodePaintOrder(
	a: PaintOrder,
	b: PaintOrder,
	c: PaintOrder,
): int32 {
	return (a as int32) | ((b as int32) << 2) | ((c as int32) << 4);
}

export enum CoordUnits {
	User,
	Px,
	Pt,
	Pc,
	Mm,
	Cm,
	In,
	Percent,
	Em,
	Ex,
}

export struct Coord {
	value: float32;
	units: CoordUnits;
}

// preserveAspectRatio, as nsvg__parseSVG reads it.
export enum Align {
	Min,
	Mid,
	Max,
}

export enum AlignType {
	None,
	Meet,
	Slice,
}

export class GradientData {
	id: uint8[] = [];
	ref: uint8[] = [];
	kind: PaintKind = PaintKind.None;
	coords: Coord[] = [];
	units: GradientUnits = GradientUnits.ObjectSpace;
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
	alignX: Align = Align.Min;
	alignY: Align = Align.Min;
	alignType: AlignType = AlignType.None;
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
		PaintOrder.Fill,
		PaintOrder.Stroke,
		PaintOrder.Markers,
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
