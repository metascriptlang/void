import { Vec2, vec2 } from "../types";

@inline export function add(a: Vec2, b: Vec2): Vec2 { return vec2(a.x + b.x, a.y + b.y); }
@inline export function sub(a: Vec2, b: Vec2): Vec2 { return vec2(a.x - b.x, a.y - b.y); }
@inline export function scale(a: Vec2, s: float32): Vec2 { return vec2(a.x * s, a.y * s); }
@inline export function dot(a: Vec2, b: Vec2): float32 { return a.x * b.x + a.y * b.y; }
@inline export function lerp(a: Vec2, b: Vec2, t: float32): Vec2 {
	return vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
}
@inline export function same(a: Vec2, b: Vec2): boolean { return a.x == b.x && a.y == b.y; }
@inline export function length(a: Vec2): float32 {
	return Math.sqrt(a.x * a.x + a.y * a.y) as float32;
}

// SkPoint::setNormalize then SkPointPriv::RotateCCW; null where the vector cannot be normalized.
@inline export function unitNormal(v: Vec2): Vec2 | null {
	const l: float32 = length(v);
	if (!(l > 0.0) || !Number.isFinite(l)) { return null; }
	return vec2(v.y / l, -v.x / l);
}

@inline export function rotate(v: Vec2, angle: float32): Vec2 {
	const c: float32 = Math.cos(angle) as float32;
	const s: float32 = Math.sin(angle) as float32;
	return vec2(v.x * c - v.y * s, v.x * s + v.y * c);
}
