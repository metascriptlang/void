const THIRD: float32 = 1.0 / 3.0;
const HALF_PI: float64 = 3.141592 / 2;
const SQRT3: float32 = 1.732050808;

// stbtt__cuberoot: pow is the double libm one, with the exponent a float 1/3.
function cuberoot(x: float32): float32 {
	if (x < 0) {
		return -(Math.pow((-x) as float64, THIRD as float64) as float32);
	}
	return Math.pow(x as float64, THIRD as float64) as float32;
}

// stbtt__solve_cubic: x^3 + a*x^2 + b*x + c = 0, roots into r.
export function solveCubic(
	a: float32,
	b: float32,
	c: float32,
	r: float32[],
): int32 {
	const s: float32 = -a / 3;
	const p: float32 = b - (a * a) / 3;
	const q: float32 = (a * (2 * a * a - 9 * b)) / 27 + c;
	const p3: float32 = p * p * p;
	const d: float32 = q * q + (4 * p3) / 27;
	if (d >= 0) {
		const z: float32 = Math.sqrt(d as float64) as float32;
		let u: float32 = (-q + z) / 2;
		let v: float32 = (-q - z) / 2;
		u = cuberoot(u);
		v = cuberoot(v);
		r[0] = s + u + v;
		return 1;
	}
	const u: float32 = Math.sqrt((-p / 3) as float64) as float32;
	const inner: float64 =
		(-Math.sqrt((-27 / p3) as float64) * (q as float64)) / 2;
	const v: float32 = (Math.acos(inner) as float32) / 3;
	const m: float32 = Math.cos(v as float64) as float32;
	const n: float32 = (Math.cos((v as float64) - HALF_PI) as float32) * SQRT3;
	r[0] = s + u * 2 * m;
	r[1] = s - u * (m + n);
	r[2] = s - u * (m - n);
	return 3;
}

@inline export function squaredDistance(
	px: float32,
	py: float32,
	sx: float32,
	sy: float32,
): float32 {
	return (px - sx) * (px - sx) + (py - sy) * (py - sy);
}
