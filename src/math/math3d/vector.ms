import { sqrtf } from "../scalar";
import { Vec4 } from "../vec4";
export { Vec4 } from "../vec4";

export const EPSILON: float32 = 1e-10;

// ---- Vec3 (h3d.Vector) ----

export struct Vec3 {
	x: float32;
	y: float32;
	z: float32;
}

@inline export function vec3(x: float32, y: float32, z: float32): Vec3 {
	return { x: x, y: y, z: z };
}

@inline export function `+`(this a: Vec3, b: Vec3): Vec3 {
	return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
}

@inline export function `-`(this a: Vec3, b: Vec3): Vec3 {
	return { x: a.x - b.x, y: a.y - b.y, z: a.z - b.z };
}

// Not an `*` overload: a second `*` on the same receiver is invisible to importing modules
// on msc 0.2.53, and `p * m` is the one that matters.
@inline export function scaled(this a: Vec3, s: float32): Vec3 {
	return { x: a.x * s, y: a.y * s, z: a.z * s };
}

@inline export function dot(this a: Vec3, b: Vec3): float32 {
	return a.x * b.x + a.y * b.y + a.z * b.z;
}

@inline export function cross(this a: Vec3, b: Vec3): Vec3 {
	return { x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x };
}

@inline export function lengthSquared(this a: Vec3): float32 {
	return a.x * a.x + a.y * a.y + a.z * a.z;
}

@inline export function length(this a: Vec3): float32 {
	return sqrtf(a.lengthSquared());
}

// h3d.Vector.normalized: a zero vector stays zero.
@inline export function normalized(this a: Vec3): Vec3 {
	const lengthSquared: float32 = a.lengthSquared();
	if (lengthSquared < EPSILON) {
		return { x: 0.0, y: 0.0, z: 0.0 };
	}
	return a.scaled(1.0 / sqrtf(lengthSquared));
}

@inline export function lerp(this a: Vec3, b: Vec3, k: float32): Vec3 {
	return { x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k, z: a.z + (b.z - a.z) * k };
}

@inline export function reflected(this v: Vec3, normal: Vec3): Vec3 {
	return v - normal.scaled(2.0 * v.dot(normal));
}

// ---- Vec4 (h3d.Vector4) ----

@inline export function vec4(x: float32, y: float32, z: float32, w: float32): Vec4 {
	return { x: x, y: y, z: z, w: w };
}

// ---- Quat (h3d.Quat) ----

export struct Quat {
	x: float32;
	y: float32;
	z: float32;
	w: float32;
}

@inline export function identityQuat(): Quat {
	return { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
}

@inline export function dot(this a: Quat, b: Quat): float32 {
	return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
}

@inline export function normalized(this q: Quat): Quat {
	const lengthSquared: float32 = q.dot(q);
	if (lengthSquared < EPSILON) {
		return identityQuat();
	}
	const k: float32 = 1.0 / sqrtf(lengthSquared);
	return { x: q.x * k, y: q.y * k, z: q.z * k, w: q.w * k };
}
