import { sqrtf } from "../../math/scalar";

const FLT_MIN: float32 = 1.17549435e-38;
export const ATTRIBUTE_STRIDE: int32 = 8;

export struct MikkVec3 {
	x: float32;
	y: float32;
	z: float32;
}

@inline export function veq(a: MikkVec3, b: MikkVec3): boolean {
	return a.x == b.x && a.y == b.y && a.z == b.z;
}

@inline export function vadd(a: MikkVec3, b: MikkVec3): MikkVec3 {
	return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
}

@inline export function vsub(a: MikkVec3, b: MikkVec3): MikkVec3 {
	return { x: a.x - b.x, y: a.y - b.y, z: a.z - b.z };
}

@inline export function vscale(s: float32, v: MikkVec3): MikkVec3 {
	return { x: s * v.x, y: s * v.y, z: s * v.z };
}

@inline export function vdot(a: MikkVec3, b: MikkVec3): float32 {
	return a.x * b.x + a.y * b.y + a.z * b.z;
}

@inline export function magnitude(this v: MikkVec3): float32 {
	return sqrtf(v.x * v.x + v.y * v.y + v.z * v.z);
}

@inline export function normalized(this v: MikkVec3): MikkVec3 {
	return vscale(1 / v.magnitude(), v);
}

@inline export function notZero(x: float32): boolean {
	return Math.abs(x) > FLT_MIN;
}

@inline export function vNotZero(v: MikkVec3): boolean {
	return notZero(v.x) || notZero(v.y) || notZero(v.z);
}

@inline export function normalizedIfNotZero(this v: MikkVec3): MikkVec3 {
	return vNotZero(v) ? v.normalized() : v;
}

@inline export function projectedOff(v: MikkVec3, n: MikkVec3): MikkVec3 {
	return vsub(v, vscale(vdot(n, v), n)).normalizedIfNotZero();
}

@inline export function cornerOf(index: int32): int32 {
	return (index >> 2) * 3 + (index & 3);
}

@inline export function positionOf(attributes: Readonly<Span<float32>>, index: int32): MikkVec3 {
	const at = cornerOf(index) * ATTRIBUTE_STRIDE;
	return { x: attributes[at], y: attributes[at + 1], z: attributes[at + 2] };
}

@inline export function normalOf(attributes: Readonly<Span<float32>>, index: int32): MikkVec3 {
	const at = cornerOf(index) * ATTRIBUTE_STRIDE;
	return { x: attributes[at + 3], y: attributes[at + 4], z: attributes[at + 5] };
}

@inline export function texCoordOf(attributes: Readonly<Span<float32>>, index: int32): MikkVec3 {
	const at = cornerOf(index) * ATTRIBUTE_STRIDE;
	return { x: attributes[at + 6], y: attributes[at + 7], z: 1.0 };
}
