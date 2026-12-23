import { absf, atan2f, cosf, sinf, sqrtf } from "../scalar";
import { Mat4 } from "./mat4";
import { EPSILON, Vec3, vec3 } from "./vector";

// ---- Quat (h3d.Quat) ----

export struct Quat {
	x: float32;
	y: float32;
	z: float32;
	w: float32;
}

export function identityQuat(): Quat {
	return { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
}

// h3d.Quat.initRotateAxis: the axis does not need to be normalized.
export function axisAngle(axis: Vec3, angle: float32): Quat {
	const s: float32 = sinf(angle * 0.5);
	const c: float32 = cosf(angle * 0.5);
	const q: Quat = { x: axis.x * s, y: axis.y * s, z: axis.z * s, w: c * axis.length() };
	return q.normalized();
}

// h3d.Quat.initRotation: Euler angles, same order as rotationEuler.
export function eulerQuat(x: float32, y: float32, z: float32): Quat {
	const sinX: float32 = sinf(x * 0.5);
	const cosX: float32 = cosf(x * 0.5);
	const sinY: float32 = sinf(y * 0.5);
	const cosY: float32 = cosf(y * 0.5);
	const sinZ: float32 = sinf(z * 0.5);
	const cosZ: float32 = cosf(z * 0.5);
	const cosYZ: float32 = cosY * cosZ;
	const sinYZ: float32 = sinY * sinZ;
	return {
		x: sinX * cosYZ - cosX * sinYZ,
		y: cosX * sinY * cosZ + sinX * cosY * sinZ,
		z: cosX * cosY * sinZ - sinX * sinY * cosZ,
		w: cosX * cosYZ + sinX * sinYZ,
	};
}

export function quatOfRotation(m: Mat4): Quat {
	const trace: float32 = m.m11 + m.m22 + m.m33;
	if (trace > 0.0) {
		const s: float32 = sqrtf(trace + 1.0) * 2.0;
		return {
			x: (m.m23 - m.m32) / s, y: (m.m31 - m.m13) / s,
			z: (m.m12 - m.m21) / s, w: 0.25 * s,
		};
	}
	if (m.m11 > m.m22 && m.m11 > m.m33) {
		const s: float32 = sqrtf(1.0 + m.m11 - m.m22 - m.m33) * 2.0;
		return {
			x: 0.25 * s, y: (m.m21 + m.m12) / s,
			z: (m.m31 + m.m13) / s, w: (m.m23 - m.m32) / s,
		};
	}
	if (m.m22 > m.m33) {
		const s: float32 = sqrtf(1.0 + m.m22 - m.m11 - m.m33) * 2.0;
		return {
			x: (m.m21 + m.m12) / s, y: 0.25 * s,
			z: (m.m32 + m.m23) / s, w: (m.m31 - m.m13) / s,
		};
	}
	const s: float32 = sqrtf(1.0 + m.m33 - m.m11 - m.m22) * 2.0;
	return {
		x: (m.m31 + m.m13) / s, y: (m.m32 + m.m23) / s,
		z: 0.25 * s, w: (m.m12 - m.m21) / s,
	};
}

// The rotation carrying unit vector `from` onto unit vector `to`, by the shortest arc.
// Half-angle form, so no arccosine: with d = from.dot(to), sin(θ/2)/sin(θ) = 1/(2cos(θ/2)).
export function quatBetween(from: Vec3, to: Vec3): Quat {
	const axis: Vec3 = from.cross(to);
	const radicand: float32 = (1.0 + from.dot(to)) * 0.5;
	// A dot product of two unit vectors can round below -1, and sqrt of that is a NaN the
	// guard below would read as false: clamp by branch, so near-opposite takes the 180° path.
	const half: float32 = radicand > 0.0 ? sqrtf(radicand) : 0.0;
	if (half < EPSILON) {
		// Opposite: a 180-degree turn about any axis perpendicular to `from` carries it onto `to`.
		const helper: Vec3 = absf(from.x) < 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
		const perpendicular: Vec3 = from.cross(helper).normalized();
		return { x: perpendicular.x, y: perpendicular.y, z: perpendicular.z, w: 0.0 };
	}
	const k: float32 = 0.5 / half;
	return { x: axis.x * k, y: axis.y * k, z: axis.z * k, w: half };
}

export function dot(this a: Quat, b: Quat): float32 {
	return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
}

export function normalized(this q: Quat): Quat {
	const lengthSquared: float32 = q.dot(q);
	if (lengthSquared < EPSILON) {
		return identityQuat();
	}
	const k: float32 = 1.0 / sqrtf(lengthSquared);
	return { x: q.x * k, y: q.y * k, z: q.z * k, w: q.w * k };
}

export function conjugate(this q: Quat): Quat {
	return { x: -q.x, y: -q.y, z: -q.z, w: q.w };
}

// h3d.Quat.multiply(q1, q2): as matrices, `(q1 * q2).toMatrix() == q2.toMatrix() * q1.toMatrix()`.
export function `*`(this a: Quat, b: Quat): Quat {
	return {
		x: a.x * b.w + a.w * b.x + a.y * b.z - a.z * b.y,
		y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
		z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
		w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
	};
}

@inline export function toMatrix(this q: Quat): Mat4 {
	const xx: float32 = q.x * q.x;
	const xy: float32 = q.x * q.y;
	const xz: float32 = q.x * q.z;
	const xw: float32 = q.x * q.w;
	const yy: float32 = q.y * q.y;
	const yz: float32 = q.y * q.z;
	const yw: float32 = q.y * q.w;
	const zz: float32 = q.z * q.z;
	const zw: float32 = q.z * q.w;
	const two: float32 = 2.0;
	const one: float32 = 1.0;
	return {
		m11: one - two * (yy + zz), m12: two * (xy + zw), m13: two * (xz - yw), m14: 0.0,
		m21: two * (xy - zw), m22: one - two * (xx + zz), m23: two * (yz + xw), m24: 0.0,
		m31: two * (xz + yw), m32: two * (yz - xw), m33: one - two * (xx + yy), m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 1.0,
	};
}

// h3d.Quat.lerp with `nearest`: flips `b` onto `a`'s hemisphere, then normalizes.
export function nlerp(this a: Quat, b: Quat, k: float32): Quat {
	const toward: float32 = a.dot(b) < 0.0 ? -k : k;
	const keep: float32 = 1.0 - k;
	const q: Quat = {
		x: a.x * keep + b.x * toward,
		y: a.y * keep + b.y * toward,
		z: a.z * keep + b.z * toward,
		w: a.w * keep + b.w * toward,
	};
	return q.normalized();
}

// DirectXMath XMScalarAcos's 7-degree minimax polynomial, for a cosine in [0, 1]; Math.acos and
// Math.sin made a slerp cost four times as much (0.70 against 0.17 ms for 24000, M3 Max,
// 2026-12-22).
function acosOfPositive(x: float32): float32 {
	const root: float32 = sqrtf(x < 1.0 ? 1.0 - x : 0.0);
	return (((((((-0.0012624911 * x + 0.00667009) * x - 0.0170881256) * x + 0.030891881) * x -
		0.0501743046) * x + 0.0889789874) * x - 0.2145988016) * x + 1.570796305) * root;
}

// DirectXMath XMScalarSin's 11-degree minimax polynomial, for an angle in [0, pi / 2].
function sineOfAcute(angle: float32): float32 {
	const s: float32 = angle * angle;
	return (((((-2.3889859e-8 * s + 2.7525562e-6) * s - 0.00019840874) * s + 0.008333331) * s -
		0.16666667) * s + 1.0) * angle;
}

export function slerp(this a: Quat, b: Quat, k: float32): Quat {
	let cosTheta: float32 = a.dot(b);
	let target: Quat = b;
	if (cosTheta < 0.0) {
		cosTheta = -cosTheta;
		target = { x: -b.x, y: -b.y, z: -b.z, w: -b.w };
	}
	let keep: float32 = 1.0 - k;
	let toward: float32 = k;
	if (1.0 - cosTheta > 0.0001) {
		const omega: float32 = acosOfPositive(cosTheta);
		const inverseSine: float32 = 1.0 / sineOfAcute(omega);
		keep = sineOfAcute((1.0 - k) * omega) * inverseSine;
		toward = sineOfAcute(k * omega) * inverseSine;
	}
	return {
		x: keep * a.x + toward * target.x,
		y: keep * a.y + toward * target.y,
		z: keep * a.z + toward * target.z,
		w: keep * a.w + toward * target.w,
	};
}

// A unit quaternion to a real power: the same axis, the angle times `exponent`.
export function pow(this q: Quat, exponent: float32): Quat {
	const vectorLength: float32 = sqrtf(q.x * q.x + q.y * q.y + q.z * q.z);
	const angle: float32 = vectorLength > EPSILON
		? atan2f(vectorLength, q.w) / vectorLength
		: 0.0;
	const logW: float32 = 0.5 * (Math.log(q.dot(q)) as float32) * exponent;
	const k: float32 = angle * exponent;
	const lx: float32 = q.x * k;
	const ly: float32 = q.y * k;
	const lz: float32 = q.z * k;
	const turn: float32 = sqrtf(lx * lx + ly * ly + lz * lz);
	const magnitude: float32 = Math.exp(logW) as float32;
	const s: float32 = turn > EPSILON ? magnitude * sinf(turn) / turn : 0.0;
	return { x: lx * s, y: ly * s, z: lz * s, w: magnitude * cosf(turn) };
}

export function direction(this q: Quat): Vec3 {
	return {
		x: 1.0 - 2.0 * (q.y * q.y + q.z * q.z),
		y: 2.0 * (q.x * q.y + q.z * q.w),
		z: 2.0 * (q.x * q.z - q.y * q.w),
	};
}

export function rightAxis(this q: Quat): Vec3 {
	return {
		x: 2.0 * (q.x * q.y - q.z * q.w),
		y: 1.0 - 2.0 * (q.x * q.x + q.z * q.z),
		z: 2.0 * (q.y * q.z + q.x * q.w),
	};
}

export function upAxis(this q: Quat): Vec3 {
	return {
		x: 2.0 * (q.x * q.z + q.y * q.w),
		y: 2.0 * (q.y * q.z - q.x * q.w),
		z: 1.0 - 2.0 * (q.x * q.x + q.y * q.y),
	};
}
