// nsvg__Paint's type; Undefined is a url whose gradient nsvg__createGradients still has to build.
export enum PaintKind {
	Undefined = -1,
	None,
	Color,
	LinearGradient,
	RadialGradient,
}

export enum LineJoin {
	Miter,
	Round,
	Bevel,
}

export enum LineCap {
	Butt,
	Round,
	Square,
}

export enum FillRule {
	NonZero,
	EvenOdd,
}

export enum PaintOrder {
	Fill,
	Markers,
	Stroke,
}

export const MAX_DASHES: int32 = 8;

export class GradientStop {
	alpha: int32 = 0;
	offset: float32 = 0.0;
}

export class Gradient {
	xform: float32[] = [1, 0, 0, 1, 0, 0];
	stops: GradientStop[] = [];
}

// The rasterizer reads a colour paint's alpha only: the mask is the alpha channel.
export class Paint {
	kind: PaintKind = PaintKind.None;
	alpha: int32 = 0;
	gradient: Gradient | null = null;
}

export class Path {
	pts: float32[] = [];
	npts: int32 = 0;
	closed: boolean = false;
	bounds: float32[] = [0, 0, 0, 0];
}

export class Shape {
	fill: Paint = new Paint();
	stroke: Paint = new Paint();
	opacity: float32 = 1.0;
	strokeWidth: float32 = 0.0;
	strokeDashOffset: float32 = 0.0;
	strokeDashArray: float32[] = [0, 0, 0, 0, 0, 0, 0, 0];
	strokeDashCount: int32 = 0;
	strokeLineJoin: LineJoin = LineJoin.Miter;
	strokeLineCap: LineCap = LineCap.Butt;
	miterLimit: float32 = 0.0;
	fillRule: FillRule = FillRule.NonZero;
	paintOrder: int32 = 0;
	visible: boolean = true;
	bounds: float32[] = [0, 0, 0, 0];
	fillGradient: uint8[] = [];
	strokeGradient: uint8[] = [];
	xform: float32[] = [1, 0, 0, 1, 0, 0];
	paths: Path[] = [];
}

export class SvgImage {
	width: float32 = 0.0;
	height: float32 = 0.0;
	shapes: Shape[] = [];
}
