import { Mat4, zeroMatrix, transposed } from "./mat4";

export function determinant3x3(this m: Mat4): float32 {
	return m.m11 * (m.m22 * m.m33 - m.m23 * m.m32) + m.m12 * (m.m23 * m.m31 - m.m21 * m.m33)
		+ m.m13 * (m.m21 * m.m32 - m.m22 * m.m31);
}

// h3d.Matrix.initInverse: a singular matrix inverts to zero, as in Heaps.
export function inverse(this m: Mat4): Mat4 {
	const r: Mat4 = {
		m11: m.m22 * m.m33 * m.m44 - m.m22 * m.m34 * m.m43 - m.m32 * m.m23 * m.m44
			+ m.m32 * m.m24 * m.m43 + m.m42 * m.m23 * m.m34 - m.m42 * m.m24 * m.m33,
		m12: -m.m12 * m.m33 * m.m44 + m.m12 * m.m34 * m.m43 + m.m32 * m.m13 * m.m44
			- m.m32 * m.m14 * m.m43 - m.m42 * m.m13 * m.m34 + m.m42 * m.m14 * m.m33,
		m13: m.m12 * m.m23 * m.m44 - m.m12 * m.m24 * m.m43 - m.m22 * m.m13 * m.m44
			+ m.m22 * m.m14 * m.m43 + m.m42 * m.m13 * m.m24 - m.m42 * m.m14 * m.m23,
		m14: -m.m12 * m.m23 * m.m34 + m.m12 * m.m24 * m.m33 + m.m22 * m.m13 * m.m34
			- m.m22 * m.m14 * m.m33 - m.m32 * m.m13 * m.m24 + m.m32 * m.m14 * m.m23,
		m21: -m.m21 * m.m33 * m.m44 + m.m21 * m.m34 * m.m43 + m.m31 * m.m23 * m.m44
			- m.m31 * m.m24 * m.m43 - m.m41 * m.m23 * m.m34 + m.m41 * m.m24 * m.m33,
		m22: m.m11 * m.m33 * m.m44 - m.m11 * m.m34 * m.m43 - m.m31 * m.m13 * m.m44
			+ m.m31 * m.m14 * m.m43 + m.m41 * m.m13 * m.m34 - m.m41 * m.m14 * m.m33,
		m23: -m.m11 * m.m23 * m.m44 + m.m11 * m.m24 * m.m43 + m.m21 * m.m13 * m.m44
			- m.m21 * m.m14 * m.m43 - m.m41 * m.m13 * m.m24 + m.m41 * m.m14 * m.m23,
		m24: m.m11 * m.m23 * m.m34 - m.m11 * m.m24 * m.m33 - m.m21 * m.m13 * m.m34
			+ m.m21 * m.m14 * m.m33 + m.m31 * m.m13 * m.m24 - m.m31 * m.m14 * m.m23,
		m31: m.m21 * m.m32 * m.m44 - m.m21 * m.m34 * m.m42 - m.m31 * m.m22 * m.m44
			+ m.m31 * m.m24 * m.m42 + m.m41 * m.m22 * m.m34 - m.m41 * m.m24 * m.m32,
		m32: -m.m11 * m.m32 * m.m44 + m.m11 * m.m34 * m.m42 + m.m31 * m.m12 * m.m44
			- m.m31 * m.m14 * m.m42 - m.m41 * m.m12 * m.m34 + m.m41 * m.m14 * m.m32,
		m33: m.m11 * m.m22 * m.m44 - m.m11 * m.m24 * m.m42 - m.m21 * m.m12 * m.m44
			+ m.m21 * m.m14 * m.m42 + m.m41 * m.m12 * m.m24 - m.m41 * m.m14 * m.m22,
		m34: -m.m11 * m.m22 * m.m34 + m.m11 * m.m24 * m.m32 + m.m21 * m.m12 * m.m34
			- m.m21 * m.m14 * m.m32 - m.m31 * m.m12 * m.m24 + m.m31 * m.m14 * m.m22,
		m41: -m.m21 * m.m32 * m.m43 + m.m21 * m.m33 * m.m42 + m.m31 * m.m22 * m.m43
			- m.m31 * m.m23 * m.m42 - m.m41 * m.m22 * m.m33 + m.m41 * m.m23 * m.m32,
		m42: m.m11 * m.m32 * m.m43 - m.m11 * m.m33 * m.m42 - m.m31 * m.m12 * m.m43
			+ m.m31 * m.m13 * m.m42 + m.m41 * m.m12 * m.m33 - m.m41 * m.m13 * m.m32,
		m43: -m.m11 * m.m22 * m.m43 + m.m11 * m.m23 * m.m42 + m.m21 * m.m12 * m.m43
			- m.m21 * m.m13 * m.m42 - m.m41 * m.m12 * m.m23 + m.m41 * m.m13 * m.m22,
		m44: m.m11 * m.m22 * m.m33 - m.m11 * m.m23 * m.m32 - m.m21 * m.m12 * m.m33
			+ m.m21 * m.m13 * m.m32 + m.m31 * m.m12 * m.m23 - m.m31 * m.m13 * m.m22,
	};
	const det: float32 = m.m11 * r.m11 + m.m12 * r.m21 + m.m13 * r.m31 + m.m14 * r.m41;
	if (isSingular(det)) {
		return zeroMatrix();
	}
	return r.scaledBy(1.0 / det);
}

// Whether a matrix of this determinant has no inverse. Heaps stops at 1e-10, which a mesh of 16-bit
// positions scaled to 1e-4 is under; three.js (Matrix4.js:762 @61de141) and Godot (basis.cpp:47
// @e7cfa29) take only 0.
export function isSingular(determinant: float32): boolean {
	return determinant == 0.0 || !Number.isFinite(determinant)
		|| !Number.isFinite(1.0 / determinant);
}

function scaledBy(this m: Mat4, k: float32): Mat4 {
	return {
		m11: m.m11 * k, m12: m.m12 * k, m13: m.m13 * k, m14: m.m14 * k,
		m21: m.m21 * k, m22: m.m22 * k, m23: m.m23 * k, m24: m.m24 * k,
		m31: m.m31 * k, m32: m.m32 * k, m33: m.m33 * k, m34: m.m34 * k,
		m41: m.m41 * k, m42: m.m42 * k, m43: m.m43 * k, m44: m.m44 * k,
	};
}

// h3d.Matrix.inverse3x4: inverse of an affine matrix.
export function inverseAffine(this m: Mat4): Mat4 {
	const r: Mat4 = {
		m11: m.m22 * m.m33 - m.m23 * m.m32,
		m12: m.m13 * m.m32 - m.m12 * m.m33,
		m13: m.m12 * m.m23 - m.m13 * m.m22,
		m14: 0.0,
		m21: m.m23 * m.m31 - m.m21 * m.m33,
		m22: m.m11 * m.m33 - m.m13 * m.m31,
		m23: m.m13 * m.m21 - m.m11 * m.m23,
		m24: 0.0,
		m31: m.m21 * m.m32 - m.m22 * m.m31,
		m32: m.m12 * m.m31 - m.m11 * m.m32,
		m33: m.m11 * m.m22 - m.m12 * m.m21,
		m34: 0.0,
		m41: -m.m21 * m.m32 * m.m43 + m.m21 * m.m33 * m.m42 + m.m31 * m.m22 * m.m43
			- m.m31 * m.m23 * m.m42 - m.m41 * m.m22 * m.m33 + m.m41 * m.m23 * m.m32,
		m42: m.m11 * m.m32 * m.m43 - m.m11 * m.m33 * m.m42 - m.m31 * m.m12 * m.m43
			+ m.m31 * m.m13 * m.m42 + m.m41 * m.m12 * m.m33 - m.m41 * m.m13 * m.m32,
		m43: -m.m11 * m.m22 * m.m43 + m.m11 * m.m23 * m.m42 + m.m21 * m.m12 * m.m43
			- m.m21 * m.m13 * m.m42 - m.m41 * m.m12 * m.m23 + m.m41 * m.m13 * m.m22,
		m44: 1.0,
	};
	const det: float32 = m.m11 * r.m11 + m.m12 * r.m21 + m.m13 * r.m31;
	if (isSingular(det)) {
		return zeroMatrix();
	}
	const k: float32 = 1.0 / det;
	return { ...r.scaledBy(k), m14: 0.0, m24: 0.0, m34: 0.0, m44: 1.0 };
}

// Signed cofactor transform for affine normals. The shader normalizes the result, so dividing by
// the determinant adds only overflow risk; its sign is enough to preserve reflected orientation.
// A rank-two transform still has a useful cofactor normal instead of collapsing every normal to 0.
export function normalMatrix(this m: Mat4): Mat4 {
	const r: Mat4 = {
		m11: m.m22 * m.m33 - m.m32 * m.m23,
		m12: -m.m12 * m.m33 + m.m32 * m.m13,
		m13: m.m12 * m.m23 - m.m22 * m.m13,
		m14: 0.0,
		m21: -m.m21 * m.m33 + m.m31 * m.m23,
		m22: m.m11 * m.m33 - m.m31 * m.m13,
		m23: -m.m11 * m.m23 + m.m21 * m.m13,
		m24: 0.0,
		m31: m.m21 * m.m32 - m.m31 * m.m22,
		m32: -m.m11 * m.m32 + m.m31 * m.m12,
		m33: m.m11 * m.m22 - m.m21 * m.m12,
		m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 0.0,
	};
	const det: float32 = m.m11 * r.m11 + m.m12 * r.m21 + m.m13 * r.m31;
	const signed: Mat4 = det < 0.0 ? r.scaledBy(-1.0) : r;
	return { ...signed.transposed(), m44: 1.0 };
}
