import { cosf, sinf } from "../scalar";
import { Vec3, Vec4, vec4 } from "./vector";

// ---- Mat4 (h3d.Matrix) ----

export struct Mat4 {
	m11: float32; m12: float32; m13: float32; m14: float32;
	m21: float32; m22: float32; m23: float32; m24: float32;
	m31: float32; m32: float32; m33: float32; m34: float32;
	m41: float32; m42: float32; m43: float32; m44: float32;
}

export function zeroMatrix(): Mat4 {
	return {
		m11: 0.0, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: 0.0, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: 0.0, m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 0.0,
	};
}

export function identity(): Mat4 {
	return {
		m11: 1.0, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: 1.0, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: 1.0, m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 1.0,
	};
}

export function translation(x: float32, y: float32, z: float32): Mat4 {
	return { ...identity(), m41: x, m42: y, m43: z };
}

export function scaling(x: float32, y: float32, z: float32): Mat4 {
	return { ...identity(), m11: x, m22: y, m33: z };
}

export function rotationX(angle: float32): Mat4 {
	const c: float32 = cosf(angle);
	const s: float32 = sinf(angle);
	return { ...identity(), m22: c, m23: s, m32: -s, m33: c };
}

export function rotationY(angle: float32): Mat4 {
	const c: float32 = cosf(angle);
	const s: float32 = sinf(angle);
	return { ...identity(), m11: c, m13: -s, m31: s, m33: c };
}

export function rotationZ(angle: float32): Mat4 {
	const c: float32 = cosf(angle);
	const s: float32 = sinf(angle);
	return { ...identity(), m11: c, m12: s, m21: -s, m22: c };
}

// h3d.Matrix.initRotation: Euler angles, X then Y then Z.
export function rotationEuler(x: float32, y: float32, z: float32): Mat4 {
	const cx: float32 = cosf(x);
	const sx: float32 = sinf(x);
	const cy: float32 = cosf(y);
	const sy: float32 = sinf(y);
	const cz: float32 = cosf(z);
	const sz: float32 = sinf(z);
	const cxsy: float32 = cx * sy;
	const sxsy: float32 = sx * sy;
	return {
		m11: cy * cz, m12: cy * sz, m13: -sy, m14: 0.0,
		m21: sxsy * cz - cx * sz, m22: sxsy * sz + cx * cz, m23: sx * cy, m24: 0.0,
		m31: cxsy * cz + sx * sz, m32: cxsy * sz - sx * cz, m33: cx * cy, m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 1.0,
	};
}

// Full 4x4 product, `a` applied first (h3d.Matrix.multiply(a, b)).
export function `*`(this a: Mat4, b: Mat4): Mat4 {
	return {
		m11: a.m11 * b.m11 + a.m12 * b.m21 + a.m13 * b.m31 + a.m14 * b.m41,
		m12: a.m11 * b.m12 + a.m12 * b.m22 + a.m13 * b.m32 + a.m14 * b.m42,
		m13: a.m11 * b.m13 + a.m12 * b.m23 + a.m13 * b.m33 + a.m14 * b.m43,
		m14: a.m11 * b.m14 + a.m12 * b.m24 + a.m13 * b.m34 + a.m14 * b.m44,

		m21: a.m21 * b.m11 + a.m22 * b.m21 + a.m23 * b.m31 + a.m24 * b.m41,
		m22: a.m21 * b.m12 + a.m22 * b.m22 + a.m23 * b.m32 + a.m24 * b.m42,
		m23: a.m21 * b.m13 + a.m22 * b.m23 + a.m23 * b.m33 + a.m24 * b.m43,
		m24: a.m21 * b.m14 + a.m22 * b.m24 + a.m23 * b.m34 + a.m24 * b.m44,

		m31: a.m31 * b.m11 + a.m32 * b.m21 + a.m33 * b.m31 + a.m34 * b.m41,
		m32: a.m31 * b.m12 + a.m32 * b.m22 + a.m33 * b.m32 + a.m34 * b.m42,
		m33: a.m31 * b.m13 + a.m32 * b.m23 + a.m33 * b.m33 + a.m34 * b.m43,
		m34: a.m31 * b.m14 + a.m32 * b.m24 + a.m33 * b.m34 + a.m34 * b.m44,

		m41: a.m41 * b.m11 + a.m42 * b.m21 + a.m43 * b.m31 + a.m44 * b.m41,
		m42: a.m41 * b.m12 + a.m42 * b.m22 + a.m43 * b.m32 + a.m44 * b.m42,
		m43: a.m41 * b.m13 + a.m42 * b.m23 + a.m43 * b.m33 + a.m44 * b.m43,
		m44: a.m41 * b.m14 + a.m42 * b.m24 + a.m43 * b.m34 + a.m44 * b.m44,
	};
}

// h3d.Matrix.multiply3x4: both operands affine, the 4th column is forced to (0, 0, 0, 1).
@inline export function multiplyAffine(this a: Mat4, b: Mat4): Mat4 {
	return {
		m11: a.m11 * b.m11 + a.m12 * b.m21 + a.m13 * b.m31,
		m12: a.m11 * b.m12 + a.m12 * b.m22 + a.m13 * b.m32,
		m13: a.m11 * b.m13 + a.m12 * b.m23 + a.m13 * b.m33,
		m14: 0.0,
		m21: a.m21 * b.m11 + a.m22 * b.m21 + a.m23 * b.m31,
		m22: a.m21 * b.m12 + a.m22 * b.m22 + a.m23 * b.m32,
		m23: a.m21 * b.m13 + a.m22 * b.m23 + a.m23 * b.m33,
		m24: 0.0,
		m31: a.m31 * b.m11 + a.m32 * b.m21 + a.m33 * b.m31,
		m32: a.m31 * b.m12 + a.m32 * b.m22 + a.m33 * b.m32,
		m33: a.m31 * b.m13 + a.m32 * b.m23 + a.m33 * b.m33,
		m34: 0.0,
		m41: a.m41 * b.m11 + a.m42 * b.m21 + a.m43 * b.m31 + b.m41,
		m42: a.m41 * b.m12 + a.m42 * b.m22 + a.m43 * b.m32 + b.m42,
		m43: a.m41 * b.m13 + a.m42 * b.m23 + a.m43 * b.m33 + b.m43,
		m44: 1.0,
	};
}

// h3d.Camera's reverseDepth: the projection with depth 1 at the near plane and 0 at the far one,
// where a float32 depth has its precision.
export function withReversedDepth(this m: Mat4): Mat4 {
	return {
		...m, m13: m.m14 - m.m13, m23: m.m24 - m.m23, m33: m.m34 - m.m33, m43: m.m44 - m.m43,
	};
}

export function transposed(this m: Mat4): Mat4 {
	return {
		m11: m.m11, m12: m.m21, m13: m.m31, m14: m.m41,
		m21: m.m12, m22: m.m22, m23: m.m32, m24: m.m42,
		m31: m.m13, m32: m.m23, m33: m.m33, m34: m.m43,
		m41: m.m14, m42: m.m24, m43: m.m34, m44: m.m44,
	};
}

export function position(this m: Mat4): Vec3 {
	return { x: m.m41, y: m.m42, z: m.m43 };
}

// Upload order: writes the 16 fields at `offset`, for a uniform block (see ../math3d.ms).
export function writeTo(this m: Mat4, out: Span<float32>, offset: int32): void {
	out[offset] = m.m11; out[offset + 1] = m.m12; out[offset + 2] = m.m13; out[offset + 3] = m.m14;
	out[offset + 4] = m.m21; out[offset + 5] = m.m22;
	out[offset + 6] = m.m23; out[offset + 7] = m.m24;
	out[offset + 8] = m.m31; out[offset + 9] = m.m32;
	out[offset + 10] = m.m33; out[offset + 11] = m.m34;
	out[offset + 12] = m.m41; out[offset + 13] = m.m42;
	out[offset + 14] = m.m43; out[offset + 15] = m.m44;
}

// h3d.Vector.transform: a point, w = 1, the 4th column ignored (affine matrices).
@inline export function `*`(this p: Vec3, m: Mat4): Vec3 {
	return {
		x: p.x * m.m11 + p.y * m.m21 + p.z * m.m31 + m.m41,
		y: p.x * m.m12 + p.y * m.m22 + p.z * m.m32 + m.m42,
		z: p.x * m.m13 + p.y * m.m23 + p.z * m.m33 + m.m43,
	};
}

// h3d.Vector.transform3x3: a direction, translation ignored.
@inline export function transformDirection(this d: Vec3, m: Mat4): Vec3 {
	return {
		x: d.x * m.m11 + d.y * m.m21 + d.z * m.m31,
		y: d.x * m.m12 + d.y * m.m22 + d.z * m.m32,
		z: d.x * m.m13 + d.y * m.m23 + d.z * m.m33,
	};
}

// Full 4x4 transform of (x, y, z, w).
@inline export function `*`(this p: Vec4, m: Mat4): Vec4 {
	return {
		x: p.x * m.m11 + p.y * m.m21 + p.z * m.m31 + p.w * m.m41,
		y: p.x * m.m12 + p.y * m.m22 + p.z * m.m32 + p.w * m.m42,
		z: p.x * m.m13 + p.y * m.m23 + p.z * m.m33 + p.w * m.m43,
		w: p.x * m.m14 + p.y * m.m24 + p.z * m.m34 + p.w * m.m44,
	};
}

// h3d.Vector.project: transform the point through a projection and divide by w.
@inline export function project(this p: Vec3, m: Mat4): Vec3 {
	const clip: Vec4 = vec4(p.x, p.y, p.z, 1.0) * m;
	const inverseW: float32 = 1.0 / clip.w;
	return { x: clip.x * inverseW, y: clip.y * inverseW, z: clip.z * inverseW };
}
