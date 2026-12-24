import { Vec3, vec3 } from "../../math/math3d";
import { Range } from "../asset";
import { Vec3f, vec3f } from "../../shader/std";

@inline export function saturate(v: float32): float32 {
	if (v < 0.0) { return 0.0; }
	if (v > 1.0) { return 1.0; }
	return v;
}

@inline export function fract(v: float32): float32 {
	return v - (Math.floor(v) as float32);
}

// Where `value` sits in `range`, as the by-speed modules sample their curves.
@inline export function within(range: Range, value: float32): float32 {
	return saturate((value - range.min) / (range.max - range.min));
}

@inline export function forBlock(v: Vec3): Vec3f { return vec3f(v.x, v.y, v.z); }
@inline export function ofBlock(v: Vec3f): Vec3 { return vec3(v.x, v.y, v.z); }
