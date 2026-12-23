import {
	FillRule,
	LineCap,
	LineJoin,
	Paint,
	PaintKind,
	Path,
	Shape,
	SvgImage,
} from "../image";
import { SvgRefusal, SvgStatus } from "../refusal";

const DOT_POINTS: int32 = 13;
const TINY_PATH_OF_STROKE: float32 = 0.05;
const DOT_KAPPA: float32 = 0.5522847498;

function dotPath(
	x: float32,
	y: float32,
	radius: float32,
	round: boolean,
): Path {
	const k: float32 = DOT_KAPPA * radius;
	const r = radius;
	const path = new Path();
	if (round) {
		path.pts = [
			x + r,
			y,
			x + r,
			y + k,
			x + k,
			y + r,
			x,
			y + r,
			x - k,
			y + r,
			x - r,
			y + k,
			x - r,
			y,
			x - r,
			y - k,
			x - k,
			y - r,
			x,
			y - r,
			x + k,
			y - r,
			x + r,
			y - k,
			x + r,
			y,
		];
	} else {
		path.pts = [
			x - r,
			y - r,
			x - r,
			y - r,
			x + r,
			y - r,
			x + r,
			y - r,
			x + r,
			y - r,
			x + r,
			y + r,
			x + r,
			y + r,
			x + r,
			y + r,
			x - r,
			y + r,
			x - r,
			y + r,
			x - r,
			y + r,
			x - r,
			y - r,
			x - r,
			y - r,
		];
	}
	path.npts = DOT_POINTS;
	path.closed = true;
	path.bounds = [x - r, y - r, x + r, y + r];
	return path;
}

function extentOf(path: Path): float32 {
	const width: float32 = path.bounds[2] - path.bounds[0];
	const height: float32 = path.bounds[3] - path.bounds[1];
	return width > height ? width : height;
}

function dotShape(shape: Shape, cap: Path): Shape {
	return {
		...shape,
		fill: { ...shape.stroke },
		stroke: new Paint(),
		strokeDashArray: [...shape.strokeDashArray],
		fillRule: FillRule.NonZero,
		bounds: [...cap.bounds],
		xform: [...shape.xform],
		paths: [cap],
	};
}

function unsupported(reason: string): Result<void, SvgRefusal> {
	return Result.err({ status: SvgStatus.Unsupported, reason });
}

// A path far smaller than its stroke is a dot that nanosvg's stroker drops: draw it as a shape.
export function drawTinyPaths(image: SvgImage): Result<void, SvgRefusal> {
	for (let s: int32 = 0; s < (image.shapes.length as int32); s++) {
		const shape = image.shapes[s];
		const stroked =
			shape.stroke.kind != PaintKind.None &&
			shape.strokeWidth > 0.0 &&
			shape.visible;
		if (!stroked) {
			continue;
		}
		let p: int32 = 0;
		while (p < (shape.paths.length as int32)) {
			const path = shape.paths[p];
			const extent = extentOf(path);
			const limit: float32 = shape.strokeWidth * TINY_PATH_OF_STROKE;
			const tiny = extent <= limit;
			const round = path.closed
				? shape.strokeLineJoin == LineJoin.Round
				: shape.strokeLineCap == LineCap.Round;
			const square = !path.closed && shape.strokeLineCap == LineCap.Square;
			const butt = !path.closed && shape.strokeLineCap == LineCap.Butt;
			if (!tiny || butt) {
				p += 1;
				continue;
			}
			if (!round && !square) {
				return unsupported(
					"a stroked path much smaller than its stroke width without round joins",
				);
			}
			if (shape.stroke.kind != PaintKind.Color) {
				return unsupported("a tiny stroked path with a gradient stroke");
			}
			if (shape.strokeDashCount > 0) {
				return unsupported("a tiny stroked path with a dash array");
			}
			const cx: float32 = (path.bounds[0] + path.bounds[2]) * 0.5;
			const cy: float32 = (path.bounds[1] + path.bounds[3]) * 0.5;
			const radius: float32 = shape.strokeWidth * 0.5;
			const cap = dotPath(cx, cy, radius, round);
			image.shapes.splice(s + 1, 0, dotShape(shape, cap));
			shape.paths.splice(p, 1);
		}
	}
	return Result.ok(null);
}
