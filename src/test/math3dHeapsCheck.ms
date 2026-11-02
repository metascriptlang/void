import {
	Vec3, Vec4, Mat4, Quat, Transform, DecomposeError, vec3, vec4, identity,
	scaling, rotationEuler, composeTransform, axisAngle, eulerQuat,
	eulerAngles, decomposed, lookAtX, directionQuat, normalQuat, pow, direction,
	rightAxis, upAxis, toMatrix, reflected, hslToRgb, rgbToHsl, rgbToHsv,
	colorHueShifted, colorSaturated, colorContrasted, colorLightened,
	colorGained, colorAdjusted, determinant3x3,
} from "../math/math3d";
import { materialColorMatrixRaw } from "../void3d/colorMatrixPass";

const HALF_PI: float32 = 1.5707963;
const PI: float32 = 3.1415927;
const TOLERANCE: float32 = 0.0001;

function close(a: float32, b: float32): boolean {
	const d: float32 = a - b;
	return Number.isFinite(a) && (d < 0.0 ? -d : d) < TOLERANCE;
}

function near(a: Vec3, x: float32, y: float32, z: float32): boolean {
	return close(a.x, x) && close(a.y, y) && close(a.z, z);
}

function nearQuat(q: Quat, x: float32, y: float32, z: float32, w: float32): boolean {
	return close(q.x, x) && close(q.y, y) && close(q.z, z) && close(q.w, w);
}

function sameRotation(a: Quat, b: Quat): boolean {
	const d: float32 = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
	return close(d < 0.0 ? -d : d, 1.0);
}

function sameMatrix(a: Mat4, b: Mat4): boolean {
	return close(a.m11, b.m11) && close(a.m12, b.m12) && close(a.m13, b.m13)
		&& close(a.m14, b.m14) && close(a.m21, b.m21) && close(a.m22, b.m22)
		&& close(a.m23, b.m23) && close(a.m24, b.m24) && close(a.m31, b.m31)
		&& close(a.m32, b.m32) && close(a.m33, b.m33) && close(a.m34, b.m34)
		&& close(a.m41, b.m41) && close(a.m42, b.m42) && close(a.m43, b.m43)
		&& close(a.m44, b.m44);
}

function rgbThrough(m: Mat4, r: float32, g: float32, b: float32): Vec3 {
	const out = materialColorMatrixRaw(vec4(r, g, b, 1.0), m);
	if (!out.ok) { return vec3(-99.0, -99.0, -99.0); }
	const c: Vec4 = out.value;
	return vec3(c.x, c.y, c.z);
}

test "euler angles read back the angles rotationEuler took, through scale and mirror" {
	const r: Mat4 = rotationEuler(0.3, -0.7, 1.1);
	assert near(r.eulerAngles(), 0.3, -0.7, 1.1);
	assert near((scaling(2.0, 3.0, 4.0) * r).eulerAngles(), 0.3, -0.7, 1.1);
	assert near((scaling(-2.0, -2.0, -2.0) * r).eulerAngles(), 0.3, -0.7, 1.1);
	assert near(eulerQuat(0.3, -0.7, 1.1).eulerAngles(), 0.3, -0.7, 1.1);
}

test "euler angles pick the smaller of the two solutions" {
	const r: Mat4 = rotationEuler(2.5, 0.2, 3.0);
	const angles: Vec3 = r.eulerAngles();
	assert near(angles, 2.5 - PI, PI - 0.2, 3.0 - PI);
	assert sameMatrix(rotationEuler(angles.x, angles.y, angles.z), r);
}

test "at gimbal lock z is 0 and x carries the combined turn" {
	const up: Vec3 = rotationEuler(0.4, HALF_PI, 0.3).eulerAngles();
	assert near(up, 0.1, HALF_PI, 0.0);
	const down: Vec3 = rotationEuler(0.4, -HALF_PI, 0.3).eulerAngles();
	assert near(down, 0.7, -HALF_PI, 0.0);
	assert sameMatrix(rotationEuler(up.x, up.y, up.z), rotationEuler(0.4, HALF_PI, 0.3));
}

test "euler angles of a matrix with a zero axis stay finite" {
	const angles: Vec3 = (scaling(0.0, 1.0, 1.0) * rotationEuler(0.3, -0.7, 1.1))
		.eulerAngles();
	assert Number.isFinite(angles.x) && Number.isFinite(angles.y);
	assert Number.isFinite(angles.z);
}

test "decomposed then composed gives the matrix back" {
	const rotation: Quat = eulerQuat(0.3, -0.7, 1.1);
	const m: Mat4 = composeTransform(vec3(5.0, -6.0, 7.0), rotation, vec3(2.0, 0.5, 3.0));
	const parts = m.decomposed();
	assert parts.ok;
	const t: Transform = parts.value;
	assert near(t.position, 5.0, -6.0, 7.0);
	assert near(t.scale, 2.0, 0.5, 3.0);
	assert sameRotation(t.rotation, rotation);
	assert sameMatrix(composeTransform(t.position, t.rotation, t.scale), m);
}

test "decomposed reads a row too long to square in float32" {
	const parts = scaling(1e20, 1e-10, 1.0).decomposed();
	assert parts.ok;
	const t: Transform = parts.value;
	assert close(t.scale.x / 1e20, 1.0) && close(t.scale.y * 1e10, 1.0);
	assert close(t.scale.z, 1.0) && sameRotation(t.rotation, eulerQuat(0.0, 0.0, 0.0));
}

test "a mirrored matrix decomposes to negated scales and a proper rotation" {
	const rotation: Quat = eulerQuat(0.2, 0.4, -0.6);
	const m: Mat4 = composeTransform(vec3(1.0, 2.0, 3.0), rotation, vec3(-2.0, -3.0, -4.0));
	const parts = m.decomposed();
	assert parts.ok;
	const t: Transform = parts.value;
	assert near(t.scale, -2.0, -3.0, -4.0);
	assert close(t.rotation.toMatrix().determinant3x3(), 1.0);
	assert sameMatrix(composeTransform(t.position, t.rotation, t.scale), m);
}

test "decomposed refuses a singular or projective matrix and drops shear" {
	const flat = scaling(0.0, 1.0, 1.0).decomposed();
	assert !flat.ok && flat.error == DecomposeError.Singular;
	const projectiveMatrix: Mat4 = { ...identity(), m14: 0.5 };
	const projective = projectiveMatrix.decomposed();
	assert !projective.ok && projective.error == DecomposeError.NotAffine;
	const sheared: Mat4 = { ...identity(), m21: 0.5 };
	const parts = sheared.decomposed();
	assert parts.ok;
	const t: Transform = parts.value;
	assert !sameMatrix(composeTransform(t.position, t.rotation, t.scale), sheared);
}

test "lookAtX puts X on the direction, Y on up cross X, Z on X cross Y" {
	const m: Mat4 = lookAtX(vec3(1.0, 1.0, 0.0));
	const k: float32 = 0.70710678;
	assert sameMatrix(m, {
		m11: k, m12: k, m13: 0.0, m14: 0.0,
		m21: -k, m22: k, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: 1.0, m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 1.0,
	});
	const straightUp: Mat4 = lookAtX(vec3(0.0, 0.0, 2.0));
	assert near(vec3(straightUp.m21, straightUp.m22, straightUp.m23), 0.0, 1.0, 0.0);
	assert near(vec3(straightUp.m31, straightUp.m32, straightUp.m33), -1.0, 0.0, 0.0);
	assert sameMatrix(lookAtX(vec3(0.0, 0.0, 0.0)), identity());
}

test "lookAtX with up parallel to the direction still gives a rotation" {
	const along: Vec3 = vec3(1.0, 1.0, 0.0);
	const m: Mat4 = lookAtX(along, along);
	const side: Vec3 = vec3(m.m21, m.m22, m.m23);
	assert close(side.dot(along.normalized()), 0.0);
	assert close(side.length(), 1.0);
	assert close(m.determinant3x3(), 1.0);
	const diagonal: Vec3 = vec3(1.0, 1.0, 1.0);
	assert close(lookAtX(diagonal, diagonal).determinant3x3(), 1.0);
}

test "directionQuat is the rotation of lookAtX" {
	assert nearQuat(directionQuat(vec3(0.0, 1.0, 0.0)), 0.0, 0.0, 0.70710678, 0.70710678);
	const q: Quat = directionQuat(vec3(1.0, 2.0, -2.0), vec3(0.0, 1.0, 0.0));
	assert nearQuat(q, -0.42925766, 0.13264791, 0.56190557, 0.69455348);
	assert near(q.direction(), 1.0 / 3.0, 2.0 / 3.0, -2.0 / 3.0);
}

test "normalQuat turns its up axis onto the normal" {
	assert nearQuat(normalQuat(vec3(0.3, 0.4, 0.866)), 0.2315, 0.11575, 0.863949, -0.431974);
	assert nearQuat(normalQuat(vec3(0.3, -0.5, -0.7)), 0.463288, 0.818254, -0.167681, 0.296156);
	assert nearQuat(
		normalQuat(vec3(0.3, 0.4, 0.866), 0.7),
		0.257156, 0.029352, 0.663447, -0.702031,
	);
	const normals: Vec3[] = [
		vec3(1.0, 2.0, 3.0), vec3(0.0, 0.6, 0.8), vec3(1.0, 0.0, 0.0),
		vec3(0.0, -1.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(0.0, 0.0, -1.0),
	];
	for (const normal of normals) {
		const unit: Vec3 = normal.normalized();
		const q: Quat = normalQuat(normal);
		assert near(q.upAxis(), unit.x, unit.y, unit.z);
		assert close(q.dot(q), 1.0);
	}
}

test "pow scales the angle about the same axis" {
	const axis: Vec3 = vec3(1.0, 2.0, 3.0).normalized();
	const half: Quat = axisAngle(axis, 1.2).pow(0.5);
	const expected: Quat = axisAngle(axis, 0.6);
	assert nearQuat(half, expected.x, expected.y, expected.z, expected.w);
	const cubed: Quat = axisAngle(vec3(0.0, 0.0, 1.0), 0.4).pow(3.0);
	assert nearQuat(cubed, 0.0, 0.0, 0.56464247, 0.82533561);
	assert nearQuat(axisAngle(axis, 0.9).pow(0.0), 0.0, 0.0, 0.0, 1.0);
}

test "direction, right and up are the rotation matrix rows" {
	const q: Quat = eulerQuat(0.3, -0.7, 1.1);
	const m: Mat4 = q.toMatrix();
	assert near(q.direction(), m.m11, m.m12, m.m13);
	assert near(q.rightAxis(), m.m21, m.m22, m.m23);
	assert near(q.upAxis(), m.m31, m.m32, m.m33);
}

test "reflected mirrors a vector about a unit normal" {
	assert near(vec3(1.0, -1.0, 0.5).reflected(vec3(0.0, 1.0, 0.0)), 1.0, 1.0, 0.5);
	assert near(vec3(2.0, 0.0, 0.0).reflected(vec3(1.0, 0.0, 0.0)), -2.0, 0.0, 0.0);
}

test "hsl and hsv conversions match their formulas and round trip" {
	const hsl: Vec3 = rgbToHsl(vec3(0.2, 0.4, 0.8));
	assert near(hsl, 3.8397244, 0.6, 0.5);
	assert near(rgbToHsv(vec3(0.2, 0.4, 0.8)), 3.8397244, 0.75, 0.8);
	assert near(hslToRgb(hsl.x, hsl.y, hsl.z), 0.2, 0.4, 0.8);
	assert near(hslToRgb(0.0), 1.0, 0.0, 0.0);
	assert near(hslToRgb(2.0 * PI / 3.0 + 2.0 * PI), 0.0, 1.0, 0.0);
	assert near(hslToRgb(-PI / 3.0, 1.0, 0.25), 0.5, 0.0, 0.5);
	assert near(rgbToHsl(vec3(0.3, 0.3, 0.3)), 0.0, 0.0, 0.3);
	assert near(rgbToHsl(vec3(1.0, 0.0, 0.5)), 5.7595865, 1.0, 0.5);
}

test "colour matrices hue-shift, contrast, lighten and gain a colour" {
	const shifted: Mat4 = identity().colorHueShifted(2.0 * PI / 3.0);
	assert near(rgbThrough(shifted, 1.0, 0.0, 0.0), 0.0, 1.0, 0.0);
	const contrasted: Mat4 = identity().colorContrasted(0.5);
	assert near(rgbThrough(contrasted, 0.2, 0.4, 0.8), 0.05, 0.35, 0.95);
	const lightened: Mat4 = identity().colorLightened(0.1);
	assert near(rgbThrough(lightened, 0.2, 0.4, 0.8), 0.3, 0.5, 0.9);
	const gained: Mat4 = identity().colorGained(0xFF8000, 0.25);
	assert near(rgbThrough(gained, 0.2, 0.4, 0.8), 0.4, 0.42549020, 0.6);
	const faded: Mat4 = { ...identity(), m44: 0.5 };
	assert close(faded.colorHueShifted(0.0).m44, 0.5);
}

test "colorAdjusted applies hue, saturation, contrast, lightness, then gain" {
	const all: Mat4 = identity().colorAdjusted({
		hue: 0.4, saturation: -0.3, contrast: 0.2, lightness: 0.05,
		gain: { color: 0x336699, alpha: 0.1 },
	});
	const chained: Mat4 = identity().colorHueShifted(0.4).colorSaturated(-0.3)
		.colorContrasted(0.2).colorLightened(0.05).colorGained(0x336699, 0.1);
	assert sameMatrix(all, chained);
	const none: Mat4 = identity().colorAdjusted({
		hue: null, saturation: null, contrast: null, lightness: null, gain: null,
	});
	assert sameMatrix(none, identity());
}
