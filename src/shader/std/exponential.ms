import { Vec2f, Vec3f, Vec4f } from "./floatVectors";
import { vec2f, vec3f, vec4f } from "./vectors";

export function sqrt(x: float32): float32 {
	if (!(x >= 0.0)) { unreachable("sqrt: the GPU result is undefined below 0"); }
	return Math.sqrt(x) as float32;
}
export function inverseSqrt(x: float32): float32 {
	if (!(x > 0.0)) { unreachable("inverseSqrt: the GPU result is undefined at or below 0"); }
	return (1.0 / Math.sqrt(x)) as float32;
}
export function exp(x: float32): float32 { return Math.exp(x) as float32; }
export function exp2(x: float32): float32 { return Math.pow(2.0, x) as float32; }
export function log(x: float32): float32 {
	if (!(x > 0.0)) { unreachable("log: the GPU result is undefined at or below 0"); }
	return Math.log(x) as float32;
}
export function log2(x: float32): float32 {
	if (!(x > 0.0)) { unreachable("log2: the GPU result is undefined at or below 0"); }
	return Math.log2(x) as float32;
}

export function pow(base: float32, exponent: float32): float32 {
	if (base < 0.0 || (base == 0.0 && exponent <= 0.0)) {
		unreachable("pow: the GPU result is undefined for a negative base, or 0 to a power <= 0");
	}
	return Math.pow(base, exponent) as float32;
}

export function sqrt(v: Vec2f): Vec2f { return vec2f(sqrt(v.x), sqrt(v.y)); }
export function sqrt(v: Vec3f): Vec3f { return vec3f(sqrt(v.x), sqrt(v.y), sqrt(v.z)); }
export function sqrt(v: Vec4f): Vec4f { return vec4f(sqrt(v.x), sqrt(v.y), sqrt(v.z), sqrt(v.w)); }
export function inverseSqrt(v: Vec2f): Vec2f { return vec2f(inverseSqrt(v.x), inverseSqrt(v.y)); }
export function inverseSqrt(v: Vec3f): Vec3f {
	return vec3f(inverseSqrt(v.x), inverseSqrt(v.y), inverseSqrt(v.z));
}
export function inverseSqrt(v: Vec4f): Vec4f {
	return vec4f(inverseSqrt(v.x), inverseSqrt(v.y), inverseSqrt(v.z), inverseSqrt(v.w));
}
export function exp(v: Vec2f): Vec2f { return vec2f(exp(v.x), exp(v.y)); }
export function exp(v: Vec3f): Vec3f { return vec3f(exp(v.x), exp(v.y), exp(v.z)); }
export function exp(v: Vec4f): Vec4f { return vec4f(exp(v.x), exp(v.y), exp(v.z), exp(v.w)); }
export function exp2(v: Vec2f): Vec2f { return vec2f(exp2(v.x), exp2(v.y)); }
export function exp2(v: Vec3f): Vec3f { return vec3f(exp2(v.x), exp2(v.y), exp2(v.z)); }
export function exp2(v: Vec4f): Vec4f { return vec4f(exp2(v.x), exp2(v.y), exp2(v.z), exp2(v.w)); }
export function log(v: Vec2f): Vec2f { return vec2f(log(v.x), log(v.y)); }
export function log(v: Vec3f): Vec3f { return vec3f(log(v.x), log(v.y), log(v.z)); }
export function log(v: Vec4f): Vec4f { return vec4f(log(v.x), log(v.y), log(v.z), log(v.w)); }
export function log2(v: Vec2f): Vec2f { return vec2f(log2(v.x), log2(v.y)); }
export function log2(v: Vec3f): Vec3f { return vec3f(log2(v.x), log2(v.y), log2(v.z)); }
export function log2(v: Vec4f): Vec4f { return vec4f(log2(v.x), log2(v.y), log2(v.z), log2(v.w)); }

export function pow(base: Vec2f, exponent: Vec2f): Vec2f {
	return vec2f(pow(base.x, exponent.x), pow(base.y, exponent.y));
}
export function pow(base: Vec3f, exponent: Vec3f): Vec3f {
	return vec3f(pow(base.x, exponent.x), pow(base.y, exponent.y), pow(base.z, exponent.z));
}
export function pow(base: Vec4f, exponent: Vec4f): Vec4f {
	return vec4f(
		pow(base.x, exponent.x),
		pow(base.y, exponent.y),
		pow(base.z, exponent.z),
		pow(base.w, exponent.w),
	);
}
