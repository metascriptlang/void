import { Bounds2D, Transform2D, Vec2, vec2 } from "./types";

// A plane-to-plane projective map [a c tx ; b d ty ; g h i]: point (x, y) goes to
// (a·x + c·y + tx, b·x + d·y + ty) / (g·x + h·y + i). The field names extend Transform2D's.
export struct Homography2D {
	a: float32;
	b: float32;
	c: float32;
	d: float32;
	tx: float32;
	ty: float32;
	g: float32;
	h: float32;
	i: float32;
}

// cc HomogeneousCoordinate::kInfiniteCoordinate (cc/base/math_util.h, chromium 924d9793):
// a point mapped next to w = 0 is clamped here rather than reaching infinity.
export const INFINITE_COORDINATE: float32 = 1000000.0;

export function identityHomography(): Homography2D {
	return { a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0, g: 0.0, h: 0.0, i: 1.0 };
}

export function homographyOf(m: Transform2D): Homography2D {
	return { a: m.a, b: m.b, c: m.c, d: m.d, tx: m.tx, ty: m.ty, g: 0.0, h: 0.0, i: 1.0 };
}

// The plane z = 0 of a CSS matrix3d, 16 numbers column-major: rows 0, 1 and 3 by columns 0, 1
// and 3, because the flattened plane has no z to carry (CSS Transforms 2 §6, transform-style flat).
export function homographyOfMatrix3d(m: Readonly<Span<float64>>): Homography2D {
	return {
		a: m[0] as float32, b: m[1] as float32, c: m[4] as float32, d: m[5] as float32,
		tx: m[12] as float32, ty: m[13] as float32,
		g: m[3] as float32, h: m[7] as float32, i: m[15] as float32,
	};
}

export function isIdentity(this m: Homography2D): boolean {
	return m.a == 1.0 && m.b == 0.0 && m.c == 0.0 && m.d == 1.0 && m.tx == 0.0 && m.ty == 0.0
		&& m.g == 0.0 && m.h == 0.0 && m.i == 1.0;
}

// m after n: (m * n)(p) = m(n(p)).
export function `*`(this m: Homography2D, n: Homography2D): Homography2D {
	return {
		a: m.a * n.a + m.c * n.b + m.tx * n.g,
		b: m.b * n.a + m.d * n.b + m.ty * n.g,
		c: m.a * n.c + m.c * n.d + m.tx * n.h,
		d: m.b * n.c + m.d * n.d + m.ty * n.h,
		tx: m.a * n.tx + m.c * n.ty + m.tx * n.i,
		ty: m.b * n.tx + m.d * n.ty + m.ty * n.i,
		g: m.g * n.a + m.h * n.b + m.i * n.g,
		h: m.g * n.c + m.h * n.d + m.i * n.h,
		i: m.g * n.tx + m.h * n.ty + m.i * n.i,
	};
}

export function determinant(this m: Homography2D): float32 {
	return m.a * (m.d * m.i - m.ty * m.h) - m.c * (m.b * m.i - m.ty * m.g)
		+ m.tx * (m.b * m.h - m.d * m.g);
}

// The adjugate, which inverts up to scale; project divides that scale away.
export function inverseHomography(m: Homography2D): Homography2D {
	return {
		a: m.d * m.i - m.ty * m.h, b: m.ty * m.g - m.b * m.i, c: m.tx * m.h - m.c * m.i,
		d: m.a * m.i - m.tx * m.g, tx: m.c * m.ty - m.tx * m.d, ty: m.tx * m.b - m.a * m.ty,
		g: m.b * m.h - m.d * m.g, h: m.c * m.g - m.a * m.h, i: m.a * m.d - m.c * m.b,
	};
}

export function planeW(this m: Homography2D, p: Vec2): float32 {
	return m.g * p.x + m.h * p.y + m.i;
}

function clampCoordinate(v: float32): float32 {
	return v < -INFINITE_COORDINATE ? -INFINITE_COORDINATE
		: (v > INFINITE_COORDINATE ? INFINITE_COORDINATE : v);
}

// cc HomogeneousCoordinate::CartesianPoint2d: divided by w and clamped. Only a point whose w is
// above zero has a meaning; planeW says which.
export function project(this m: Homography2D, p: Vec2): Vec2 {
	const w: float32 = m.planeW(p);
	return vec2(clampCoordinate((m.a * p.x + m.c * p.y + m.tx) / w),
		clampCoordinate((m.b * p.x + m.d * p.y + m.ty) / w));
}

struct Homogeneous {
	x: float32;
	y: float32;
	w: float32;
}

function lift(m: Homography2D, x: float32, y: float32): Homogeneous {
	return { x: m.a * x + m.c * y + m.tx, y: m.b * x + m.d * y + m.ty, w: m.g * x + m.h * y + m.i };
}

const STATIONARY_POINT_EPSILON: float32 = 0.00001;

function absf(v: float32): float32 { return v < 0.0 ? -v : v; }

// cc homogeneousLimitAtZero: where one coordinate goes as w falls to zero along an edge.
function limitAtZero(a1: float32, w1: float32, a2: float32, w2: float32, t: float32): float32 {
	if (absf(a1 * w2 / w1 / a2 - 1.0) > STATIONARY_POINT_EPSILON) {
		return (1.0 - t) * a1 + t * a2 > 0.0 ? INFINITE_COORDINATE : -INFINITE_COORDINATE;
	}
	return a1 / w1;
}

function include(ref out: Bounds2D, x: float32, y: float32): void {
	if (x < out.xMin) { out.xMin = x; }
	if (y < out.yMin) { out.yMin = y; }
	if (x > out.xMax) { out.xMax = x; }
	if (y > out.yMax) { out.yMax = y; }
}

function includeVertex(ref out: Bounds2D, p: Homogeneous, q: Homogeneous): void {
	if (p.w > 0.0) {
		include(out, clampCoordinate(p.x / p.w), clampCoordinate(p.y / p.w));
	}
	if ((p.w > 0.0) != (q.w > 0.0)) {
		const t: float32 = p.w / (p.w - q.w);
		include(out, limitAtZero(p.x, p.w, q.x, q.w, t), limitAtZero(p.y, p.w, q.y, q.w, t));
	}
}

// cc MathUtil::ComputeEnclosingClippedRect (cc/base/math_util.cc, chromium 924d9793): the bounds
// of the rect's image with the part at w <= 0 clipped away, where each edge crossing w = 0 adds the
// limit it reaches. A rect wholly at w <= 0 maps to nothing and leaves `out` as it was.
export function clippedBounds(m: Homography2D, r: Bounds2D, ref out: Bounds2D): void {
	const p1: Homogeneous = lift(m, r.xMin, r.yMin);
	const p2: Homogeneous = lift(m, r.xMax, r.yMin);
	const p3: Homogeneous = lift(m, r.xMax, r.yMax);
	const p4: Homogeneous = lift(m, r.xMin, r.yMax);
	includeVertex(out, p1, p2);
	includeVertex(out, p2, p3);
	includeVertex(out, p3, p4);
	includeVertex(out, p4, p1);
}

// The plane point `m` maps to `p`, through the inverse, cc MathUtil::ProjectPoint's job for a hit:
// false where no point with w above zero lands on `p`, or where `m` folds the plane to a line.
export function unproject(this m: Homography2D, ref p: Vec2): boolean {
	if (m.determinant() == 0.0) { return false; }
	const inv: Homography2D = inverseHomography(m);
	const w: float32 = inv.planeW(p);
	if (w == 0.0) { return false; }
	const q: Vec2 = vec2((inv.a * p.x + inv.c * p.y + inv.tx) / w, (inv.b * p.x + inv.d * p.y + inv.ty) / w);
	if (!(m.planeW(q) > 0.0)) { return false; }
	p = q;
	return true;
}
