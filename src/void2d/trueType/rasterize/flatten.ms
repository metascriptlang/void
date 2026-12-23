import { Vertex, VERTEX_CUBIC, VERTEX_CURVE, VERTEX_LINE, VERTEX_MOVE } from "../fontInfo";

export struct Point {
	x: float32;
	y: float32;
}
const MAX_TESSELLATION_DEPTH: int32 = 16;

function addCurvePoint(ref points: Vec<Point>, x: float32, y: float32): void {
	points.push({ x: x, y: y });
}

function tesselateCurve(
	ref points: Vec<Point>,
	x0: float32,
	y0: float32,
	x1: float32,
	y1: float32,
	x2: float32,
	y2: float32,
	flatnessSquared: float32,
	n: int32,
): void {
	const mx: float32 = (x0 + 2 * x1 + x2) / 4;
	const my: float32 = (y0 + 2 * y1 + y2) / 4;
	const dx: float32 = (x0 + x2) / 2 - mx;
	const dy: float32 = (y0 + y2) / 2 - my;
	if (n > MAX_TESSELLATION_DEPTH) {
		return;
	}
	if (dx * dx + dy * dy > flatnessSquared) {
		tesselateCurve(
			points,
			x0,
			y0,
			(x0 + x1) / 2.0,
			(y0 + y1) / 2.0,
			mx,
			my,
			flatnessSquared,
			n + 1,
		);
		tesselateCurve(
			points,
			mx,
			my,
			(x1 + x2) / 2.0,
			(y1 + y2) / 2.0,
			x2,
			y2,
			flatnessSquared,
			n + 1,
		);
	} else {
		addCurvePoint(points, x2, y2);
	}
}

// stbtt__tesselate_cubic: appends the flattened points; the C count pass is `points.length`.
export function tesselateCubic(
	ref points: Vec<Point>,
	x0: float32,
	y0: float32,
	x1: float32,
	y1: float32,
	x2: float32,
	y2: float32,
	x3: float32,
	y3: float32,
	flatnessSquared: float32,
	n: int32,
): void {
	const dx0: float32 = x1 - x0;
	const dy0: float32 = y1 - y0;
	const dx1: float32 = x2 - x1;
	const dy1: float32 = y2 - y1;
	const dx2: float32 = x3 - x2;
	const dy2: float32 = y3 - y2;
	const dx: float32 = x3 - x0;
	const dy: float32 = y3 - y0;
	const longlen: float32 = (Math.sqrt((dx0 * dx0 + dy0 * dy0) as float64) +
		Math.sqrt((dx1 * dx1 + dy1 * dy1) as float64) +
		Math.sqrt((dx2 * dx2 + dy2 * dy2) as float64)) as float32;
	const shortlen: float32 = Math.sqrt(
		(dx * dx + dy * dy) as float64,
	) as float32;
	const flatness: float32 = longlen * longlen - shortlen * shortlen;
	if (n > MAX_TESSELLATION_DEPTH) {
		return;
	}
	if (flatness > flatnessSquared) {
		const x01: float32 = (x0 + x1) / 2;
		const y01: float32 = (y0 + y1) / 2;
		const x12: float32 = (x1 + x2) / 2;
		const y12: float32 = (y1 + y2) / 2;
		const x23: float32 = (x2 + x3) / 2;
		const y23: float32 = (y2 + y3) / 2;
		const xa: float32 = (x01 + x12) / 2;
		const ya: float32 = (y01 + y12) / 2;
		const xb: float32 = (x12 + x23) / 2;
		const yb: float32 = (y12 + y23) / 2;
		const mx: float32 = (xa + xb) / 2;
		const my: float32 = (ya + yb) / 2;
		tesselateCubic(
			points,
			x0,
			y0,
			x01,
			y01,
			xa,
			ya,
			mx,
			my,
			flatnessSquared,
			n + 1,
		);
		tesselateCubic(
			points,
			mx,
			my,
			xb,
			yb,
			x23,
			y23,
			x3,
			y3,
			flatnessSquared,
			n + 1,
		);
	} else {
		addCurvePoint(points, x3, y3);
	}
}

export struct Flattened {
	points: Vec<Point>;
	lengths: Vec<int32>;
}

// stbtt_FlattenCurves: the contours' points and their lengths; no lengths when there is no move.
export function flattenCurves(
	vertices: Readonly<Span<Vertex>>,
	flatness: float32,
): Flattened {
	let flat: Flattened = { points: [], lengths: [] };
	let moves: int32 = 0;
	for (let i: int32 = 0; i < (vertices.length as int32); i++) {
		if (vertices[i].kind == VERTEX_MOVE) {
			moves += 1;
		}
	}
	if (moves == 0) {
		return flat;
	}
	const flatnessSquared: float32 = flatness * flatness;
	let start: int32 = 0;
	let n: int32 = -1;
	let x: float32 = 0;
	let y: float32 = 0;
	for (let i: int32 = 0; i < (vertices.length as int32); i++) {
		const v = vertices[i];
		match (v.kind) {
			VERTEX_MOVE => {
				if (n >= 0) {
					flat.lengths.push((flat.points.length as int32) - start);
				}
				n += 1;
				start = flat.points.length as int32;
				x = v.x as float32;
				y = v.y as float32;
				addCurvePoint(flat.points, x, y);
			},
			VERTEX_LINE => {
				x = v.x as float32;
				y = v.y as float32;
				addCurvePoint(flat.points, x, y);
			},
			VERTEX_CURVE => {
				tesselateCurve(
					flat.points,
					x,
					y,
					v.cx as float32,
					v.cy as float32,
					v.x as float32,
					v.y as float32,
					flatnessSquared,
					0,
				);
				x = v.x as float32;
				y = v.y as float32;
			},
			VERTEX_CUBIC => {
				tesselateCubic(
					flat.points,
					x,
					y,
					v.cx as float32,
					v.cy as float32,
					v.cx1 as float32,
					v.cy1 as float32,
					v.x as float32,
					v.y as float32,
					flatnessSquared,
					0,
				);
				x = v.x as float32;
				y = v.y as float32;
			},
			_ => {
			},
		};
	}
	flat.lengths.push((flat.points.length as int32) - start);
	return flat;
}
