import { atan2f, sqrtf } from "../scalar";
import { determinant3x3, isSingular } from "./inverse";
import { Mat4, identity, position } from "./mat4";
import { axisAngle, quatOfRotation, toMatrix } from "./quat";
import { EPSILON, Quat, Vec3, vec3 } from "./vector";

// Local transform of h3d.scene.Object: scale, then rotate, then translate.
@inline export function composeTransform(position: Vec3, rotation: Quat, scale: Vec3): Mat4 {
	const r: Mat4 = rotation.toMatrix();
	return {
		m11: r.m11 * scale.x, m12: r.m12 * scale.x, m13: r.m13 * scale.x, m14: 0.0,
		m21: r.m21 * scale.y, m22: r.m22 * scale.y, m23: r.m23 * scale.y, m24: 0.0,
		m31: r.m31 * scale.z, m32: r.m32 * scale.z, m33: r.m33 * scale.z, m34: 0.0,
		m41: position.x, m42: position.y, m43: position.z, m44: 1.0,
	};
}

export struct Transform {
	position: Vec3;
	rotation: Quat;
	scale: Vec3;
}

export enum DecomposeError {
	NotAffine,
	Singular,
}

// Row lengths; all three negated when the matrix mirrors, so the rest is a
// proper rotation.
function rowLength(x: float32, y: float32, z: float32): float32 {
	const wideX: float64 = x as float64;
	const wideY: float64 = y as float64;
	const wideZ: float64 = z as float64;
	return Math.sqrt(wideX * wideX + wideY * wideY + wideZ * wideZ) as float32;
}

function signedScale(this m: Mat4): Vec3 {
	const scale: Vec3 = {
		x: rowLength(m.m11, m.m12, m.m13),
		y: rowLength(m.m21, m.m22, m.m23),
		z: rowLength(m.m31, m.m32, m.m33),
	};
	return m.determinant3x3() < 0.0 ? scale.scaled(-1.0) : scale;
}

function inverseOrZero(a: float32): float32 { return a == 0.0 ? 0.0 : 1.0 / a; }

function unscaledRotation(this m: Mat4, scale: Vec3): Mat4 {
	const kx: float32 = inverseOrZero(scale.x);
	const ky: float32 = inverseOrZero(scale.y);
	const kz: float32 = inverseOrZero(scale.z);
	return {
		m11: m.m11 * kx, m12: m.m12 * kx, m13: m.m13 * kx, m14: 0.0,
		m21: m.m21 * ky, m22: m.m22 * ky, m23: m.m23 * ky, m24: 0.0,
		m31: m.m31 * kz, m32: m.m32 * kz, m33: m.m33 * kz, m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 1.0,
	};
}

// The inverse of composeTransform. Shear has no slot in a Transform and is
// dropped; compose the result again to detect it.
export function decomposed(this m: Mat4): Result<Transform, DecomposeError> {
	if (m.m14 != 0.0 || m.m24 != 0.0 || m.m34 != 0.0 || m.m44 != 1.0) {
		return Result.err(DecomposeError.NotAffine);
	}
	const determinant: float32 = m.determinant3x3();
	if (isSingular(determinant)) {
		return Result.err(DecomposeError.Singular);
	}
	const scale: Vec3 = m.signedScale();
	return Result.ok({
		position: m.position(),
		rotation: quatOfRotation(m.unscaledRotation(scale)),
		scale: scale,
	});
}

const GIMBAL_COSINE: float32 = 0.01;

// The angles rotationEuler takes, scale removed; of the two solutions the one
// with the smaller angles. Near gimbal lock z is 0 and x carries the turn.
export function eulerAngles(this m: Mat4): Vec3 {
	const r: Mat4 = m.unscaledRotation(m.signedScale());
	const cosineY: float32 = sqrtf(r.m11 * r.m11 + r.m12 * r.m12);
	if (cosineY <= GIMBAL_COSINE) {
		return vec3(atan2f(-r.m32, r.m22), atan2f(-r.m13, cosineY), 0.0);
	}
	const first: Vec3 = vec3(
		atan2f(r.m23, r.m33),
		atan2f(-r.m13, cosineY),
		atan2f(r.m12, r.m11),
	);
	const second: Vec3 = vec3(
		atan2f(-r.m23, -r.m33),
		atan2f(-r.m13, -cosineY),
		atan2f(-r.m12, -r.m11),
	);
	return first.lengthSquared() < second.lengthSquared() ? first : second;
}

// A unit vector perpendicular to `unit`, kept to (y, z, x) when that already is.
function perpendicular(this unit: Vec3): Vec3 {
	const turned: Vec3 = vec3(unit.y, unit.z, unit.x);
	const side: Vec3 = (turned - unit.scaled(turned.dot(unit))).normalized();
	if (side.lengthSquared() > 0.0) { return side; }
	return vec3(-unit.y, unit.x, 0.0).normalized();
}

// Rows: X along `direction`, Y = up × X, Z = X × Y. A zero direction gives the
// identity; an `up` parallel to it picks another perpendicular Y.
// PENDING3D: look-at-parallel-up-orthonormal
export function lookAtX(
	direction: Vec3,
	up: Vec3 = vec3(0.0, 0.0, 1.0),
): Mat4 {
	const forward: Vec3 = direction.normalized();
	if (forward.lengthSquared() == 0.0) { return identity(); }
	let side: Vec3 = up.cross(forward).normalized();
	if (side.lengthSquared() == 0.0) { side = forward.perpendicular(); }
	const top: Vec3 = forward.cross(side);
	return {
		m11: forward.x, m12: forward.y, m13: forward.z, m14: 0.0,
		m21: side.x, m22: side.y, m23: side.z, m24: 0.0,
		m31: top.x, m32: top.y, m33: top.z, m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 1.0,
	};
}

export function eulerAngles(this q: Quat): Vec3 {
	return q.toMatrix().eulerAngles();
}

export function directionQuat(
	direction: Vec3,
	up: Vec3 = vec3(0.0, 0.0, 1.0),
): Quat {
	return quatOfRotation(lookAtX(direction, up));
}

// The rotation whose up axis is `normal`, X down the slope, then turned by
// `angle` about the normal. A horizontal normal takes X straight up.
// PENDING3D: normal-quat-maps-up-to-normal
export function normalQuat(normal: Vec3, angle: float32 = 0.0): Quat {
	const n: Vec3 = normal.normalized();
	const vertical: float32 = n.z < 0.0 ? -1.0 : 1.0;
	const up: Vec3 = vec3(0.0, 0.0, vertical);
	const flat: Vec3 = vec3(n.x, n.y, 0.0).normalized();
	const forward: Vec3 = n.cross(n.cross(flat));
	let base: Quat = directionQuat(forward, up);
	if (flat.lengthSquared() == 0.0) {
		base = directionQuat(vec3(1.0, 0.0, 0.0), up);
	} else if (forward.lengthSquared() < EPSILON) {
		base = directionQuat(vec3(0.0, 0.0, 1.0), n);
	}
	if (angle == 0.0) { return base; }
	return axisAngle(n, angle) * base;
}
