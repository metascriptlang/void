import { Vec2f, Vec3f, Vec4f } from "./floatVectors";
import { vec2f, vec3f, vec4f } from "./vectors";

export function sin(x: float32): float32 { return Math.sin(x) as float32; }
export function cos(x: float32): float32 { return Math.cos(x) as float32; }
export function tan(x: float32): float32 { return Math.tan(x) as float32; }
export function asin(x: float32): float32 {
	if (!(Math.abs(x) <= 1.0)) { unreachable("asin: the GPU result is undefined past -1 or 1"); }
	return Math.asin(x) as float32;
}
export function acos(x: float32): float32 {
	if (!(Math.abs(x) <= 1.0)) { unreachable("acos: the GPU result is undefined past -1 or 1"); }
	return Math.acos(x) as float32;
}
export function atan(x: float32): float32 { return Math.atan(x) as float32; }
export function atan2(y: float32, x: float32): float32 {
	if (x == 0.0 && y == 0.0) { unreachable("atan2: the GPU result is undefined at (0, 0)"); }
	return Math.atan2(y, x) as float32;
}
export function sinh(x: float32): float32 { return Math.sinh(x) as float32; }
export function cosh(x: float32): float32 { return Math.cosh(x) as float32; }
export function tanh(x: float32): float32 { return Math.tanh(x) as float32; }
export function asinh(x: float32): float32 { return Math.asinh(x) as float32; }
export function acosh(x: float32): float32 {
	if (!(x >= 1.0)) { unreachable("acosh: the GPU result is undefined below 1"); }
	return Math.acosh(x) as float32;
}
export function atanh(x: float32): float32 {
	if (!(Math.abs(x) < 1.0)) {
		unreachable("atanh: the GPU result is undefined at or past -1 and 1");
	}
	return Math.atanh(x) as float32;
}
export function degrees(x: float32): float32 { return (x * 180.0 / Math.PI) as float32; }
export function radians(x: float32): float32 { return (x * Math.PI / 180.0) as float32; }

export function sin(v: Vec2f): Vec2f { return vec2f(sin(v.x), sin(v.y)); }
export function sin(v: Vec3f): Vec3f { return vec3f(sin(v.x), sin(v.y), sin(v.z)); }
export function sin(v: Vec4f): Vec4f { return vec4f(sin(v.x), sin(v.y), sin(v.z), sin(v.w)); }
export function cos(v: Vec2f): Vec2f { return vec2f(cos(v.x), cos(v.y)); }
export function cos(v: Vec3f): Vec3f { return vec3f(cos(v.x), cos(v.y), cos(v.z)); }
export function cos(v: Vec4f): Vec4f { return vec4f(cos(v.x), cos(v.y), cos(v.z), cos(v.w)); }
export function tan(v: Vec2f): Vec2f { return vec2f(tan(v.x), tan(v.y)); }
export function tan(v: Vec3f): Vec3f { return vec3f(tan(v.x), tan(v.y), tan(v.z)); }
export function tan(v: Vec4f): Vec4f { return vec4f(tan(v.x), tan(v.y), tan(v.z), tan(v.w)); }
export function asin(v: Vec2f): Vec2f { return vec2f(asin(v.x), asin(v.y)); }
export function asin(v: Vec3f): Vec3f { return vec3f(asin(v.x), asin(v.y), asin(v.z)); }
export function asin(v: Vec4f): Vec4f { return vec4f(asin(v.x), asin(v.y), asin(v.z), asin(v.w)); }
export function acos(v: Vec2f): Vec2f { return vec2f(acos(v.x), acos(v.y)); }
export function acos(v: Vec3f): Vec3f { return vec3f(acos(v.x), acos(v.y), acos(v.z)); }
export function acos(v: Vec4f): Vec4f { return vec4f(acos(v.x), acos(v.y), acos(v.z), acos(v.w)); }
export function atan(v: Vec2f): Vec2f { return vec2f(atan(v.x), atan(v.y)); }
export function atan(v: Vec3f): Vec3f { return vec3f(atan(v.x), atan(v.y), atan(v.z)); }
export function atan(v: Vec4f): Vec4f { return vec4f(atan(v.x), atan(v.y), atan(v.z), atan(v.w)); }
export function sinh(v: Vec2f): Vec2f { return vec2f(sinh(v.x), sinh(v.y)); }
export function sinh(v: Vec3f): Vec3f { return vec3f(sinh(v.x), sinh(v.y), sinh(v.z)); }
export function sinh(v: Vec4f): Vec4f { return vec4f(sinh(v.x), sinh(v.y), sinh(v.z), sinh(v.w)); }
export function cosh(v: Vec2f): Vec2f { return vec2f(cosh(v.x), cosh(v.y)); }
export function cosh(v: Vec3f): Vec3f { return vec3f(cosh(v.x), cosh(v.y), cosh(v.z)); }
export function cosh(v: Vec4f): Vec4f { return vec4f(cosh(v.x), cosh(v.y), cosh(v.z), cosh(v.w)); }
export function tanh(v: Vec2f): Vec2f { return vec2f(tanh(v.x), tanh(v.y)); }
export function tanh(v: Vec3f): Vec3f { return vec3f(tanh(v.x), tanh(v.y), tanh(v.z)); }
export function tanh(v: Vec4f): Vec4f { return vec4f(tanh(v.x), tanh(v.y), tanh(v.z), tanh(v.w)); }
export function asinh(v: Vec2f): Vec2f { return vec2f(asinh(v.x), asinh(v.y)); }
export function asinh(v: Vec3f): Vec3f { return vec3f(asinh(v.x), asinh(v.y), asinh(v.z)); }
export function asinh(v: Vec4f): Vec4f {
	return vec4f(asinh(v.x), asinh(v.y), asinh(v.z), asinh(v.w));
}
export function acosh(v: Vec2f): Vec2f { return vec2f(acosh(v.x), acosh(v.y)); }
export function acosh(v: Vec3f): Vec3f { return vec3f(acosh(v.x), acosh(v.y), acosh(v.z)); }
export function acosh(v: Vec4f): Vec4f {
	return vec4f(acosh(v.x), acosh(v.y), acosh(v.z), acosh(v.w));
}
export function atanh(v: Vec2f): Vec2f { return vec2f(atanh(v.x), atanh(v.y)); }
export function atanh(v: Vec3f): Vec3f { return vec3f(atanh(v.x), atanh(v.y), atanh(v.z)); }
export function atanh(v: Vec4f): Vec4f {
	return vec4f(atanh(v.x), atanh(v.y), atanh(v.z), atanh(v.w));
}

export function degrees(v: Vec2f): Vec2f { return vec2f(degrees(v.x), degrees(v.y)); }
export function degrees(v: Vec3f): Vec3f { return vec3f(degrees(v.x), degrees(v.y), degrees(v.z)); }
export function degrees(v: Vec4f): Vec4f {
	return vec4f(degrees(v.x), degrees(v.y), degrees(v.z), degrees(v.w));
}
export function radians(v: Vec2f): Vec2f { return vec2f(radians(v.x), radians(v.y)); }
export function radians(v: Vec3f): Vec3f { return vec3f(radians(v.x), radians(v.y), radians(v.z)); }
export function radians(v: Vec4f): Vec4f {
	return vec4f(radians(v.x), radians(v.y), radians(v.z), radians(v.w));
}

export function atan2(y: Vec2f, x: Vec2f): Vec2f { return vec2f(atan2(y.x, x.x), atan2(y.y, x.y)); }
export function atan2(y: Vec3f, x: Vec3f): Vec3f {
	return vec3f(atan2(y.x, x.x), atan2(y.y, x.y), atan2(y.z, x.z));
}
export function atan2(y: Vec4f, x: Vec4f): Vec4f {
	return vec4f(atan2(y.x, x.x), atan2(y.y, x.y), atan2(y.z, x.z), atan2(y.w, x.w));
}
