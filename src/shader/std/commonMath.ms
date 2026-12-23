import { Vec2f, Vec3f, Vec4f } from "./floatVectors";
import { Vec2i, vec2f, vec2i, vec3f, vec4f } from "./vectors";

export function abs(x: float32): float32 { return Math.abs(x) as float32; }
export function sign(x: float32): float32 { return Math.sign(x) as float32; }
export function floor(x: float32): float32 { return Math.floor(x) as float32; }
export function ceil(x: float32): float32 { return Math.ceil(x) as float32; }
export function trunc(x: float32): float32 { return Math.trunc(x) as float32; }
export function fract(x: float32): float32 { return x - floor(x); }

export function round(x: float32): float32 {
	const down = Math.floor(x);
	const rest = x - down;
	return (rest > 0.5 || rest == 0.5 && down % 2.0 != 0.0 ? down + 1.0 : down) as float32;
}

export function max(a: float32, b: float32): float32 { return a < b ? b : a; }
export function min(a: float32, b: float32): float32 { return b < a ? b : a; }
export function clamp(v: float32, low: float32, high: float32): float32 {
	if (low > high) { unreachable("clamp: the GPU result is undefined when low > high"); }
	return min(max(v, low), high);
}
export function saturate(x: float32): float32 { return clamp(x, 0.0, 1.0); }
export function mix(a: float32, b: float32, t: float32): float32 { return a * (1.0 - t) + b * t; }
export function step(edge: float32, x: float32): float32 { return edge <= x ? 1.0 : 0.0; }
export function smoothstep(low: float32, high: float32, x: float32): float32 {
	if (!(low < high)) { unreachable("smoothstep: the GPU result is undefined when low >= high"); }
	const t = clamp((x - low) / (high - low), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}
export function fma(a: float32, b: float32, c: float32): float32 {
	return ((a as float64) * (b as float64) + (c as float64)) as float32;
}

export function abs(x: int32): int32 { return x < 0 && x != -2147483648 ? -x : x; }
export function sign(x: int32): int32 { return x > 0 ? 1 : x < 0 ? -1 : 0; }
export function max(a: int32, b: int32): int32 { return a < b ? b : a; }
export function min(a: int32, b: int32): int32 { return b < a ? b : a; }
export function clamp(v: int32, low: int32, high: int32): int32 {
	if (low > high) { unreachable("clamp: the GPU result is undefined when low > high"); }
	return min(max(v, low), high);
}
export function max(a: uint32, b: uint32): uint32 { return a < b ? b : a; }
export function min(a: uint32, b: uint32): uint32 { return b < a ? b : a; }
export function clamp(v: uint32, low: uint32, high: uint32): uint32 {
	if (low > high) { unreachable("clamp: the GPU result is undefined when low > high"); }
	return min(max(v, low), high);
}
export function clamp(v: Vec2i, low: Vec2i, high: Vec2i): Vec2i {
	return vec2i(clamp(v.x, low.x, high.x), clamp(v.y, low.y, high.y));
}

export function abs(v: Vec2f): Vec2f { return vec2f(abs(v.x), abs(v.y)); }
export function abs(v: Vec3f): Vec3f { return vec3f(abs(v.x), abs(v.y), abs(v.z)); }
export function abs(v: Vec4f): Vec4f { return vec4f(abs(v.x), abs(v.y), abs(v.z), abs(v.w)); }
export function sign(v: Vec2f): Vec2f { return vec2f(sign(v.x), sign(v.y)); }
export function sign(v: Vec3f): Vec3f { return vec3f(sign(v.x), sign(v.y), sign(v.z)); }
export function sign(v: Vec4f): Vec4f { return vec4f(sign(v.x), sign(v.y), sign(v.z), sign(v.w)); }
export function floor(v: Vec2f): Vec2f { return vec2f(floor(v.x), floor(v.y)); }
export function floor(v: Vec3f): Vec3f { return vec3f(floor(v.x), floor(v.y), floor(v.z)); }
export function floor(v: Vec4f): Vec4f {
	return vec4f(floor(v.x), floor(v.y), floor(v.z), floor(v.w));
}
export function ceil(v: Vec2f): Vec2f { return vec2f(ceil(v.x), ceil(v.y)); }
export function ceil(v: Vec3f): Vec3f { return vec3f(ceil(v.x), ceil(v.y), ceil(v.z)); }
export function ceil(v: Vec4f): Vec4f { return vec4f(ceil(v.x), ceil(v.y), ceil(v.z), ceil(v.w)); }
export function round(v: Vec2f): Vec2f { return vec2f(round(v.x), round(v.y)); }
export function round(v: Vec3f): Vec3f { return vec3f(round(v.x), round(v.y), round(v.z)); }
export function round(v: Vec4f): Vec4f {
	return vec4f(round(v.x), round(v.y), round(v.z), round(v.w));
}
export function trunc(v: Vec2f): Vec2f { return vec2f(trunc(v.x), trunc(v.y)); }
export function trunc(v: Vec3f): Vec3f { return vec3f(trunc(v.x), trunc(v.y), trunc(v.z)); }
export function trunc(v: Vec4f): Vec4f {
	return vec4f(trunc(v.x), trunc(v.y), trunc(v.z), trunc(v.w));
}
export function fract(v: Vec2f): Vec2f { return vec2f(fract(v.x), fract(v.y)); }
export function fract(v: Vec3f): Vec3f { return vec3f(fract(v.x), fract(v.y), fract(v.z)); }
export function fract(v: Vec4f): Vec4f {
	return vec4f(fract(v.x), fract(v.y), fract(v.z), fract(v.w));
}

export function saturate(v: Vec2f): Vec2f { return vec2f(saturate(v.x), saturate(v.y)); }
export function saturate(v: Vec3f): Vec3f {
	return vec3f(saturate(v.x), saturate(v.y), saturate(v.z));
}
export function saturate(v: Vec4f): Vec4f {
	return vec4f(saturate(v.x), saturate(v.y), saturate(v.z), saturate(v.w));
}

export function max(a: Vec2f, b: Vec2f): Vec2f { return vec2f(max(a.x, b.x), max(a.y, b.y)); }
export function max(a: Vec3f, b: Vec3f): Vec3f {
	return vec3f(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z));
}
export function max(a: Vec4f, b: Vec4f): Vec4f {
	return vec4f(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z), max(a.w, b.w));
}
export function min(a: Vec2f, b: Vec2f): Vec2f { return vec2f(min(a.x, b.x), min(a.y, b.y)); }
export function min(a: Vec3f, b: Vec3f): Vec3f {
	return vec3f(min(a.x, b.x), min(a.y, b.y), min(a.z, b.z));
}
export function min(a: Vec4f, b: Vec4f): Vec4f {
	return vec4f(min(a.x, b.x), min(a.y, b.y), min(a.z, b.z), min(a.w, b.w));
}
export function clamp(v: Vec2f, low: Vec2f, high: Vec2f): Vec2f {
	return vec2f(clamp(v.x, low.x, high.x), clamp(v.y, low.y, high.y));
}
export function clamp(v: Vec3f, low: Vec3f, high: Vec3f): Vec3f {
	return vec3f(clamp(v.x, low.x, high.x), clamp(v.y, low.y, high.y), clamp(v.z, low.z, high.z));
}
export function clamp(v: Vec4f, low: Vec4f, high: Vec4f): Vec4f {
	return vec4f(
		clamp(v.x, low.x, high.x),
		clamp(v.y, low.y, high.y),
		clamp(v.z, low.z, high.z),
		clamp(v.w, low.w, high.w),
	);
}
export function mix(a: Vec2f, b: Vec2f, t: Vec2f): Vec2f {
	return vec2f(mix(a.x, b.x, t.x), mix(a.y, b.y, t.y));
}
export function mix(a: Vec3f, b: Vec3f, t: Vec3f): Vec3f {
	return vec3f(mix(a.x, b.x, t.x), mix(a.y, b.y, t.y), mix(a.z, b.z, t.z));
}
export function mix(a: Vec4f, b: Vec4f, t: Vec4f): Vec4f {
	return vec4f(mix(a.x, b.x, t.x), mix(a.y, b.y, t.y), mix(a.z, b.z, t.z), mix(a.w, b.w, t.w));
}
export function mix(a: Vec2f, b: Vec2f, t: float32): Vec2f {
	return vec2f(mix(a.x, b.x, t), mix(a.y, b.y, t));
}
export function mix(a: Vec3f, b: Vec3f, t: float32): Vec3f {
	return vec3f(mix(a.x, b.x, t), mix(a.y, b.y, t), mix(a.z, b.z, t));
}
export function mix(a: Vec4f, b: Vec4f, t: float32): Vec4f {
	return vec4f(mix(a.x, b.x, t), mix(a.y, b.y, t), mix(a.z, b.z, t), mix(a.w, b.w, t));
}
export function step(edge: Vec2f, x: Vec2f): Vec2f {
	return vec2f(step(edge.x, x.x), step(edge.y, x.y));
}
export function step(edge: Vec3f, x: Vec3f): Vec3f {
	return vec3f(step(edge.x, x.x), step(edge.y, x.y), step(edge.z, x.z));
}
export function step(edge: Vec4f, x: Vec4f): Vec4f {
	return vec4f(step(edge.x, x.x), step(edge.y, x.y), step(edge.z, x.z), step(edge.w, x.w));
}
export function smoothstep(low: Vec2f, high: Vec2f, x: Vec2f): Vec2f {
	return vec2f(smoothstep(low.x, high.x, x.x), smoothstep(low.y, high.y, x.y));
}
export function smoothstep(low: Vec3f, high: Vec3f, x: Vec3f): Vec3f {
	return vec3f(
		smoothstep(low.x, high.x, x.x),
		smoothstep(low.y, high.y, x.y),
		smoothstep(low.z, high.z, x.z),
	);
}
export function smoothstep(low: Vec4f, high: Vec4f, x: Vec4f): Vec4f {
	return vec4f(
		smoothstep(low.x, high.x, x.x),
		smoothstep(low.y, high.y, x.y),
		smoothstep(low.z, high.z, x.z),
		smoothstep(low.w, high.w, x.w),
	);
}
export function fma(a: Vec2f, b: Vec2f, c: Vec2f): Vec2f {
	return vec2f(fma(a.x, b.x, c.x), fma(a.y, b.y, c.y));
}
export function fma(a: Vec3f, b: Vec3f, c: Vec3f): Vec3f {
	return vec3f(fma(a.x, b.x, c.x), fma(a.y, b.y, c.y), fma(a.z, b.z, c.z));
}
export function fma(a: Vec4f, b: Vec4f, c: Vec4f): Vec4f {
	return vec4f(fma(a.x, b.x, c.x), fma(a.y, b.y, c.y), fma(a.z, b.z, c.z), fma(a.w, b.w, c.w));
}
