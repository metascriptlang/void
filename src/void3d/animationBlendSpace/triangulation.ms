export enum AnimationBlendSpaceError {
	PointCount,
	NonFinite,
	Degenerate,
	Triangulation,
	Smooth,
	Delta,
	Target,
	Curve,
	Compose,
}

export struct BlendSpaceTriangle {
	a: int32;
	b: int32;
	c: int32;
}

struct BlendSpaceEdge {
	a: int32;
	b: int32;
}

function inCircle(
	xs: Readonly<Span<float64>>,
	ys: Readonly<Span<float64>>,
	point: int32,
	triangle: BlendSpaceTriangle,
): boolean {
	const epsilon: float64 = 1e-10;
	const x1: float64 = xs[triangle.a]; const y1: float64 = ys[triangle.a];
	const x2: float64 = xs[triangle.b]; const y2: float64 = ys[triangle.b];
	const x3: float64 = xs[triangle.c]; const y3: float64 = ys[triangle.c];
	if (Math.abs(y1 - y2) < epsilon && Math.abs(y2 - y3) < epsilon) { return false; }
	let xc: float64 = 0.0;
	let yc: float64 = 0.0;
	if (Math.abs(y2 - y1) < epsilon) {
		const m2: float64 = -(x3 - x2) / (y3 - y2);
		xc = (x2 + x1) * 0.5;
		yc = m2 * (xc - (x2 + x3) * 0.5) + (y2 + y3) * 0.5;
	} else if (Math.abs(y3 - y2) < epsilon) {
		const m1: float64 = -(x2 - x1) / (y2 - y1);
		xc = (x3 + x2) * 0.5;
		yc = m1 * (xc - (x1 + x2) * 0.5) + (y1 + y2) * 0.5;
	} else {
		const m1: float64 = -(x2 - x1) / (y2 - y1);
		const m2: float64 = -(x3 - x2) / (y3 - y2);
		const mx1: float64 = (x1 + x2) * 0.5;
		const mx2: float64 = (x2 + x3) * 0.5;
		const my1: float64 = (y1 + y2) * 0.5;
		const my2: float64 = (y2 + y3) * 0.5;
		xc = (m1 * mx1 - m2 * mx2 + my2 - my1) / (m1 - m2);
		yc = m1 * (xc - mx1) + my1;
	}
	const rx: float64 = x2 - xc;
	const ry: float64 = y2 - yc;
	const dx: float64 = xs[point] - xc;
	const dy: float64 = ys[point] - yc;
	return dx * dx + dy * dy <= rx * rx + ry * ry;
}

function sameEdge(this a: BlendSpaceEdge, b: BlendSpaceEdge): boolean {
	return (a.a == b.a && a.b == b.b) || (a.a == b.b && a.b == b.a);
}

export function triangulate(
	pointX: Readonly<Span<float64>>,
	pointY: Readonly<Span<float64>>,
): Result<Vec<BlendSpaceTriangle>, AnimationBlendSpaceError> {
	const count: int32 = pointX.length as int32;
	if (count < 3 || pointY.length != pointX.length) {
		return Result.err(AnimationBlendSpaceError.PointCount);
	}
	let xs: Vec<float64> = [];
	let ys: Vec<float64> = [];
	let xMin: float64 = pointX[0]; let xMax: float64 = pointX[0];
	let yMin: float64 = pointY[0]; let yMax: float64 = pointY[0];
	for (let i = 0; i < count; i++) {
		xs.push(pointX[i]); ys.push(pointY[i]);
		xMin = Math.min(xMin, pointX[i]); xMax = Math.max(xMax, pointX[i]);
		yMin = Math.min(yMin, pointY[i]); yMax = Math.max(yMax, pointY[i]);
	}
	const dx: float64 = xMax - xMin;
	const dy: float64 = yMax - yMin;
	const dmax: float64 = dx > dy ? dx : dy;
	const xMid: float64 = (xMax + xMin) * 0.5;
	const yMid: float64 = (yMax + yMin) * 0.5;
	xs.push(xMid - 2.0 * dmax); ys.push(yMid - dmax);
	xs.push(xMid); ys.push(yMid + 2.0 * dmax);
	xs.push(xMid + 2.0 * dmax); ys.push(yMid - dmax);
	let triangles: Vec<BlendSpaceTriangle> = [{ a: count, b: count + 1, c: count + 2 }];
	const limit: int32 = 4 * count;
	for (let i = 0; i < count; i++) {
		let edges: Vec<BlendSpaceEdge> = [];
		let j: int32 = 0;
		while (j < triangles.length) {
			if (inCircle(xs, ys, i, triangles[j])) {
				edges.push({ a: triangles[j].a, b: triangles[j].b });
				edges.push({ a: triangles[j].b, b: triangles[j].c });
				edges.push({ a: triangles[j].c, b: triangles[j].a });
				triangles.splice(j, 1);
			} else { j++; }
		}
		let first: int32 = (edges.length as int32) - 2;
		while (first >= 0) {
			let second: int32 = (edges.length as int32) - 1;
			while (second >= first + 1) {
				if (edges[first].sameEdge(edges[second])) {
					edges.splice(second, 1);
					edges.splice(first, 1);
					second--;
				}
				second--;
			}
			first--;
		}
		for (const edge of edges) {
			if (triangles.length >= limit) {
				return Result.err(AnimationBlendSpaceError.Triangulation);
			}
			triangles.push({ a: edge.a, b: edge.b, c: i });
		}
	}
	let kept: Vec<BlendSpaceTriangle> = [];
	for (const triangle of triangles) {
		if (triangle.a < count && triangle.b < count && triangle.c < count) { kept.push(triangle); }
	}
	return Result.ok(move kept);
}
