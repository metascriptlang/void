// Rotations and placements in float64, which model files write and whose pivots cancel badly in float32.

export struct Real3 {
	x: float64;
	y: float64;
	z: float64;
}

export struct Real4 {
	x: float64;
	y: float64;
	z: float64;
	w: float64;
}

export const ZERO3: Real3 = { x: 0.0, y: 0.0, z: 0.0 };
export const ONE3: Real3 = { x: 1.0, y: 1.0, z: 1.0 };
export const NO_TURN: Real4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

export function real3(x: float64, y: float64, z: float64): Real3 { return { x: x, y: y, z: z }; }

export function plus(a: Real3, b: Real3): Real3 { return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z }; }

export function minus(a: Real3, b: Real3): Real3 { return { x: a.x - b.x, y: a.y - b.y, z: a.z - b.z }; }

export function times(a: Real3, b: Real3): Real3 { return { x: a.x * b.x, y: a.y * b.y, z: a.z * b.z }; }

export function scaled(a: Real3, by: float64): Real3 { return { x: a.x * by, y: a.y * by, z: a.z * by }; }

export function crossed(a: Real3, b: Real3): Real3 {
	return { x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x };
}

export function dotted(a: Real3, b: Real3): float64 { return a.x * b.x + a.y * b.y + a.z * b.z; }

export function lengthOf(a: Real3): float64 { return Math.sqrt(dotted(a, a)); }

export function isNear(a: Real3, b: Real3, within: float64): boolean {
	return Math.abs(a.x - b.x) <= within && Math.abs(a.y - b.y) <= within && Math.abs(a.z - b.z) <= within;
}

// The turn of b, then the turn of a.
export function turned(a: Real4, b: Real4): Real4 {
	return {
		x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
		y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
		z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
		w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
	};
}

export function reversed(a: Real4): Real4 { return { x: -a.x, y: -a.y, z: -a.z, w: a.w }; }

export function unitTurn(a: Real4): Real4 {
	const length = Math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z + a.w * a.w);
	if (!(length > 0.0)) { return NO_TURN; }
	return { x: a.x / length, y: a.y / length, z: a.z / length, w: a.w / length };
}

export function rotated(by: Real4, v: Real3): Real3 {
	const axis = real3(by.x, by.y, by.z);
	const across = scaled(crossed(axis, v), 2.0);
	return plus(plus(v, scaled(across, by.w)), crossed(axis, across));
}

export function blendedTurn(from: Real4, to: Real4, share: float64): Real4 {
	let cosine = from.x * to.x + from.y * to.y + from.z * to.z + from.w * to.w;
	const sign: float64 = cosine < 0.0 ? -1.0 : 1.0;
	cosine *= sign;
	let first = 1.0 - share;
	let second = share;
	if (cosine < 0.999999) {
		const angle = Math.acos(cosine);
		const sine = Math.sin(angle);
		first = Math.sin(first * angle) / sine;
		second = Math.sin(second * angle) / sine;
	}
	second *= sign;
	return unitTurn({
		x: from.x * first + to.x * second, y: from.y * first + to.y * second,
		z: from.z * first + to.z * second, w: from.w * first + to.w * second,
	});
}

const RADIANS: float64 = 0.017453292519943295;

function aboutAxis(axis: int32, degrees: float64): Real4 {
	const half = degrees * RADIANS * 0.5;
	const sine = Math.sin(half);
	return {
		x: axis == 0 ? sine : 0.0, y: axis == 1 ? sine : 0.0, z: axis == 2 ? sine : 0.0, w: Math.cos(half),
	};
}

// Turns about fixed axes, `first` before `second` before `third` (0 x, 1 y, 2 z), in degrees.
export function eulerTurn(degrees: Real3, first: int32, second: int32, third: int32): Real4 {
	return turned(
		aboutAxis(third, axisOf(degrees, third)),
		turned(aboutAxis(second, axisOf(degrees, second)), aboutAxis(first, axisOf(degrees, first))),
	);
}

// The degrees eulerTurn makes `turn` of; at a pole, where the first and third turn the same way, the
// third is 0.
export function eulerDegrees(turn: Real4, first: int32, second: int32, third: int32): Real3 {
	const axes: Affine = placed(ZERO3, turn, ONE3);
	const sign: float64 = (second - first + 3) % 3 == 1 ? 1.0 : -1.0;
	const sine = Math.min(Math.max(-sign * axisOf(columnOf(axes, first), third), -1.0), 1.0);
	let a: float64 = 0.0;
	let c: float64 = 0.0;
	if (Math.abs(sine) < 0.9999999) {
		a = Math.atan2(sign * axisOf(columnOf(axes, second), third), axisOf(columnOf(axes, third), third));
		c = Math.atan2(sign * axisOf(columnOf(axes, first), second), axisOf(columnOf(axes, first), first));
	} else {
		a = Math.atan2(-sign * axisOf(columnOf(axes, third), second), axisOf(columnOf(axes, second), second));
	}
	const b = Math.asin(sine);
	return real3(
		(first == 0 ? a : (second == 0 ? b : c)) / RADIANS, (first == 1 ? a : (second == 1 ? b : c)) / RADIANS,
		(first == 2 ? a : (second == 2 ? b : c)) / RADIANS,
	);
}

function columnOf(m: Affine, axis: int32): Real3 { return axis == 0 ? m.x : (axis == 1 ? m.y : m.z); }

export function axisOf(v: Real3, axis: int32): float64 { return axis == 0 ? v.x : (axis == 1 ? v.y : v.z); }

// A matrix by its columns: where it takes the axes, and the origin.
export struct Affine {
	x: Real3;
	y: Real3;
	z: Real3;
	origin: Real3;
}

export function placed(position: Real3, turn: Real4, scale: Real3): Affine {
	return {
		x: scaled(rotated(turn, real3(1.0, 0.0, 0.0)), scale.x),
		y: scaled(rotated(turn, real3(0.0, 1.0, 0.0)), scale.y),
		z: scaled(rotated(turn, real3(0.0, 0.0, 1.0)), scale.z),
		origin: position,
	};
}

export function direction(m: Affine, v: Real3): Real3 {
	return plus(plus(scaled(m.x, v.x), scaled(m.y, v.y)), scaled(m.z, v.z));
}

export function point(m: Affine, v: Real3): Real3 { return plus(direction(m, v), m.origin); }

// b, then a.
export function joined(a: Affine, b: Affine): Affine {
	return { x: direction(a, b.x), y: direction(a, b.y), z: direction(a, b.z), origin: point(a, b.origin) };
}

export function determinant(m: Affine): float64 { return dotted(m.x, crossed(m.y, m.z)); }

// null when `m` flattens space, so nothing undoes it.
export function undone(m: Affine): Affine | null {
	const size = determinant(m);
	if (size == 0.0 || !Number.isFinite(1.0 / size)) { return null; }
	const across = scaled(crossed(m.y, m.z), 1.0 / size);
	const up = scaled(crossed(m.z, m.x), 1.0 / size);
	const along = scaled(crossed(m.x, m.y), 1.0 / size);
	return {
		x: real3(across.x, up.x, along.x), y: real3(across.y, up.y, along.y), z: real3(across.z, up.z, along.z),
		origin: scaled(real3(dotted(across, m.origin), dotted(up, m.origin), dotted(along, m.origin)), -1.0),
	};
}

// The turn of a matrix whose columns are unit vectors at right angles, right-handed.
export function turnOf(m: Affine): Real4 {
	const trace = m.x.x + m.y.y + m.z.z;
	if (trace > 0.0) {
		return unitTurn({ x: m.y.z - m.z.y, y: m.z.x - m.x.z, z: m.x.y - m.y.x, w: 1.0 + trace });
	}
	if (m.x.x >= m.y.y && m.x.x >= m.z.z) {
		return unitTurn({ x: 1.0 + m.x.x - m.y.y - m.z.z, y: m.x.y + m.y.x, z: m.x.z + m.z.x, w: m.y.z - m.z.y });
	}
	if (m.y.y >= m.z.z) {
		return unitTurn({ x: m.x.y + m.y.x, y: 1.0 + m.y.y - m.x.x - m.z.z, z: m.y.z + m.z.y, w: m.z.x - m.x.z });
	}
	return unitTurn({ x: m.x.z + m.z.x, y: m.y.z + m.z.y, z: 1.0 + m.z.z - m.x.x - m.y.y, w: m.x.y - m.y.x });
}
