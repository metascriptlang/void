import { sqrt } from "./exponential";
import { Vec2f, Vec3f, Vec4f } from "./floatVectors";
import {
	Vec2i,
	Vec2u,
	Vec3i,
	Vec3u,
	Vec4i,
	Vec4u,
	vec2f,
	vec2i,
	vec2u,
	vec3f,
	vec3i,
	vec3u,
	vec4f,
	vec4i,
	vec4u,
} from "./vectors";

export function `+`(this a: Vec2f, b: Vec2f): Vec2f { return vec2f(a.x + b.x, a.y + b.y); }
export function `-`(this a: Vec2f, b: Vec2f): Vec2f { return vec2f(a.x - b.x, a.y - b.y); }
export function `*`(this a: Vec2f, b: Vec2f): Vec2f { return vec2f(a.x * b.x, a.y * b.y); }
export function `/`(this a: Vec2f, b: Vec2f): Vec2f { return vec2f(a.x / b.x, a.y / b.y); }
export function `%`(this a: Vec2f, b: Vec2f): Vec2f { return vec2f(a.x % b.x, a.y % b.y); }
export function `+`(this a: Vec2f, s: float32): Vec2f { return vec2f(a.x + s, a.y + s); }
export function `-`(this a: Vec2f, s: float32): Vec2f { return vec2f(a.x - s, a.y - s); }
export function `*`(this a: Vec2f, s: float32): Vec2f { return vec2f(a.x * s, a.y * s); }
export function `/`(this a: Vec2f, s: float32): Vec2f { return vec2f(a.x / s, a.y / s); }
export function `%`(this a: Vec2f, s: float32): Vec2f { return vec2f(a.x % s, a.y % s); }
export function `+`(this s: float32, a: Vec2f): Vec2f { return vec2f(s + a.x, s + a.y); }
export function `-`(this s: float32, a: Vec2f): Vec2f { return vec2f(s - a.x, s - a.y); }
export function `*`(this s: float32, a: Vec2f): Vec2f { return vec2f(s * a.x, s * a.y); }
export function `/`(this s: float32, a: Vec2f): Vec2f { return vec2f(s / a.x, s / a.y); }
export function `%`(this s: float32, a: Vec2f): Vec2f { return vec2f(s % a.x, s % a.y); }
export function `-`(this a: Vec2f): Vec2f { return vec2f(-a.x, -a.y); }
export function `+`(this a: Vec3f, b: Vec3f): Vec3f {
	return vec3f(a.x + b.x, a.y + b.y, a.z + b.z);
}
export function `-`(this a: Vec3f, b: Vec3f): Vec3f {
	return vec3f(a.x - b.x, a.y - b.y, a.z - b.z);
}
export function `*`(this a: Vec3f, b: Vec3f): Vec3f {
	return vec3f(a.x * b.x, a.y * b.y, a.z * b.z);
}
export function `/`(this a: Vec3f, b: Vec3f): Vec3f {
	return vec3f(a.x / b.x, a.y / b.y, a.z / b.z);
}
export function `%`(this a: Vec3f, b: Vec3f): Vec3f {
	return vec3f(a.x % b.x, a.y % b.y, a.z % b.z);
}
export function `+`(this a: Vec3f, s: float32): Vec3f { return vec3f(a.x + s, a.y + s, a.z + s); }
export function `-`(this a: Vec3f, s: float32): Vec3f { return vec3f(a.x - s, a.y - s, a.z - s); }
export function `*`(this a: Vec3f, s: float32): Vec3f { return vec3f(a.x * s, a.y * s, a.z * s); }
export function `/`(this a: Vec3f, s: float32): Vec3f { return vec3f(a.x / s, a.y / s, a.z / s); }
export function `%`(this a: Vec3f, s: float32): Vec3f { return vec3f(a.x % s, a.y % s, a.z % s); }
export function `+`(this s: float32, a: Vec3f): Vec3f { return vec3f(s + a.x, s + a.y, s + a.z); }
export function `-`(this s: float32, a: Vec3f): Vec3f { return vec3f(s - a.x, s - a.y, s - a.z); }
export function `*`(this s: float32, a: Vec3f): Vec3f { return vec3f(s * a.x, s * a.y, s * a.z); }
export function `/`(this s: float32, a: Vec3f): Vec3f { return vec3f(s / a.x, s / a.y, s / a.z); }
export function `%`(this s: float32, a: Vec3f): Vec3f { return vec3f(s % a.x, s % a.y, s % a.z); }
export function `-`(this a: Vec3f): Vec3f { return vec3f(-a.x, -a.y, -a.z); }
export function `+`(this a: Vec4f, b: Vec4f): Vec4f {
	return vec4f(a.x + b.x, a.y + b.y, a.z + b.z, a.w + b.w);
}
export function `-`(this a: Vec4f, b: Vec4f): Vec4f {
	return vec4f(a.x - b.x, a.y - b.y, a.z - b.z, a.w - b.w);
}
export function `*`(this a: Vec4f, b: Vec4f): Vec4f {
	return vec4f(a.x * b.x, a.y * b.y, a.z * b.z, a.w * b.w);
}
export function `/`(this a: Vec4f, b: Vec4f): Vec4f {
	return vec4f(a.x / b.x, a.y / b.y, a.z / b.z, a.w / b.w);
}
export function `%`(this a: Vec4f, b: Vec4f): Vec4f {
	return vec4f(a.x % b.x, a.y % b.y, a.z % b.z, a.w % b.w);
}
export function `+`(this a: Vec4f, s: float32): Vec4f {
	return vec4f(a.x + s, a.y + s, a.z + s, a.w + s);
}
export function `-`(this a: Vec4f, s: float32): Vec4f {
	return vec4f(a.x - s, a.y - s, a.z - s, a.w - s);
}
export function `*`(this a: Vec4f, s: float32): Vec4f {
	return vec4f(a.x * s, a.y * s, a.z * s, a.w * s);
}
export function `/`(this a: Vec4f, s: float32): Vec4f {
	return vec4f(a.x / s, a.y / s, a.z / s, a.w / s);
}
export function `%`(this a: Vec4f, s: float32): Vec4f {
	return vec4f(a.x % s, a.y % s, a.z % s, a.w % s);
}
export function `+`(this s: float32, a: Vec4f): Vec4f {
	return vec4f(s + a.x, s + a.y, s + a.z, s + a.w);
}
export function `-`(this s: float32, a: Vec4f): Vec4f {
	return vec4f(s - a.x, s - a.y, s - a.z, s - a.w);
}
export function `*`(this s: float32, a: Vec4f): Vec4f {
	return vec4f(s * a.x, s * a.y, s * a.z, s * a.w);
}
export function `/`(this s: float32, a: Vec4f): Vec4f {
	return vec4f(s / a.x, s / a.y, s / a.z, s / a.w);
}
export function `%`(this s: float32, a: Vec4f): Vec4f {
	return vec4f(s % a.x, s % a.y, s % a.z, s % a.w);
}
export function `-`(this a: Vec4f): Vec4f { return vec4f(-a.x, -a.y, -a.z, -a.w); }
export function `+`(this a: Vec2i, b: Vec2i): Vec2i { return vec2i(a.x + b.x, a.y + b.y); }
export function `-`(this a: Vec2i, b: Vec2i): Vec2i { return vec2i(a.x - b.x, a.y - b.y); }
export function `*`(this a: Vec2i, b: Vec2i): Vec2i { return vec2i(a.x * b.x, a.y * b.y); }
export function `+`(this a: Vec2i, s: int32): Vec2i { return vec2i(a.x + s, a.y + s); }
export function `-`(this a: Vec2i, s: int32): Vec2i { return vec2i(a.x - s, a.y - s); }
export function `*`(this a: Vec2i, s: int32): Vec2i { return vec2i(a.x * s, a.y * s); }
export function `+`(this s: int32, a: Vec2i): Vec2i { return vec2i(s + a.x, s + a.y); }
export function `-`(this s: int32, a: Vec2i): Vec2i { return vec2i(s - a.x, s - a.y); }
export function `*`(this s: int32, a: Vec2i): Vec2i { return vec2i(s * a.x, s * a.y); }
export function `-`(this a: Vec2i): Vec2i { return vec2i(-a.x, -a.y); }
export function `&`(this a: Vec2i, b: Vec2i): Vec2i { return vec2i(a.x & b.x, a.y & b.y); }
export function `|`(this a: Vec2i, b: Vec2i): Vec2i { return vec2i(a.x | b.x, a.y | b.y); }
export function `^`(this a: Vec2i, b: Vec2i): Vec2i { return vec2i(a.x ^ b.x, a.y ^ b.y); }
export function `<<`(this a: Vec2i, b: Vec2i): Vec2i { return vec2i(a.x << b.x, a.y << b.y); }
export function `>>`(this a: Vec2i, b: Vec2i): Vec2i { return vec2i(a.x >> b.x, a.y >> b.y); }
export function `&`(this a: Vec3i, b: Vec3i): Vec3i {
	return vec3i(a.x & b.x, a.y & b.y, a.z & b.z);
}
export function `|`(this a: Vec3i, b: Vec3i): Vec3i {
	return vec3i(a.x | b.x, a.y | b.y, a.z | b.z);
}
export function `^`(this a: Vec3i, b: Vec3i): Vec3i {
	return vec3i(a.x ^ b.x, a.y ^ b.y, a.z ^ b.z);
}
export function `<<`(this a: Vec3i, b: Vec3i): Vec3i {
	return vec3i(a.x << b.x, a.y << b.y, a.z << b.z);
}
export function `>>`(this a: Vec3i, b: Vec3i): Vec3i {
	return vec3i(a.x >> b.x, a.y >> b.y, a.z >> b.z);
}
export function `&`(this a: Vec4i, b: Vec4i): Vec4i {
	return vec4i(a.x & b.x, a.y & b.y, a.z & b.z, a.w & b.w);
}
export function `|`(this a: Vec4i, b: Vec4i): Vec4i {
	return vec4i(a.x | b.x, a.y | b.y, a.z | b.z, a.w | b.w);
}
export function `^`(this a: Vec4i, b: Vec4i): Vec4i {
	return vec4i(a.x ^ b.x, a.y ^ b.y, a.z ^ b.z, a.w ^ b.w);
}
export function `<<`(this a: Vec4i, b: Vec4i): Vec4i {
	return vec4i(a.x << b.x, a.y << b.y, a.z << b.z, a.w << b.w);
}
export function `>>`(this a: Vec4i, b: Vec4i): Vec4i {
	return vec4i(a.x >> b.x, a.y >> b.y, a.z >> b.z, a.w >> b.w);
}
export function `&`(this a: Vec2u, b: Vec2u): Vec2u { return vec2u(a.x & b.x, a.y & b.y); }
export function `|`(this a: Vec2u, b: Vec2u): Vec2u { return vec2u(a.x | b.x, a.y | b.y); }
export function `^`(this a: Vec2u, b: Vec2u): Vec2u { return vec2u(a.x ^ b.x, a.y ^ b.y); }
export function `<<`(this a: Vec2u, b: Vec2u): Vec2u { return vec2u(a.x << b.x, a.y << b.y); }
export function `>>`(this a: Vec2u, b: Vec2u): Vec2u { return vec2u(a.x >> b.x, a.y >> b.y); }
export function `&`(this a: Vec3u, b: Vec3u): Vec3u {
	return vec3u(a.x & b.x, a.y & b.y, a.z & b.z);
}
export function `|`(this a: Vec3u, b: Vec3u): Vec3u {
	return vec3u(a.x | b.x, a.y | b.y, a.z | b.z);
}
export function `^`(this a: Vec3u, b: Vec3u): Vec3u {
	return vec3u(a.x ^ b.x, a.y ^ b.y, a.z ^ b.z);
}
export function `<<`(this a: Vec3u, b: Vec3u): Vec3u {
	return vec3u(a.x << b.x, a.y << b.y, a.z << b.z);
}
export function `>>`(this a: Vec3u, b: Vec3u): Vec3u {
	return vec3u(a.x >> b.x, a.y >> b.y, a.z >> b.z);
}
export function `&`(this a: Vec4u, b: Vec4u): Vec4u {
	return vec4u(a.x & b.x, a.y & b.y, a.z & b.z, a.w & b.w);
}
export function `|`(this a: Vec4u, b: Vec4u): Vec4u {
	return vec4u(a.x | b.x, a.y | b.y, a.z | b.z, a.w | b.w);
}
export function `^`(this a: Vec4u, b: Vec4u): Vec4u {
	return vec4u(a.x ^ b.x, a.y ^ b.y, a.z ^ b.z, a.w ^ b.w);
}
export function `<<`(this a: Vec4u, b: Vec4u): Vec4u {
	return vec4u(a.x << b.x, a.y << b.y, a.z << b.z, a.w << b.w);
}
export function `>>`(this a: Vec4u, b: Vec4u): Vec4u {
	return vec4u(a.x >> b.x, a.y >> b.y, a.z >> b.z, a.w >> b.w);
}

export function dot(a: Vec2f, b: Vec2f): float32 { return a.x * b.x + a.y * b.y; }
export function dot(a: Vec3f, b: Vec3f): float32 { return a.x * b.x + a.y * b.y + a.z * b.z; }
export function dot(a: Vec4f, b: Vec4f): float32 {
	return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
}
export function cross(a: Vec3f, b: Vec3f): Vec3f {
	return { x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x };
}
export function length(v: Vec2f): float32 { return Math.sqrt(dot(v, v)) as float32; }
export function length(v: Vec3f): float32 { return Math.sqrt(dot(v, v)) as float32; }
export function length(v: Vec4f): float32 { return Math.sqrt(dot(v, v)) as float32; }
export function distance(a: Vec2f, b: Vec2f): float32 { return length(a - b); }
export function distance(a: Vec3f, b: Vec3f): float32 { return length(a - b); }
export function distance(a: Vec4f, b: Vec4f): float32 { return length(a - b); }

function directionLength(size: float32): float32 {
	if (size == 0.0) { unreachable("normalize: the GPU result is undefined for a zero vector"); }
	return size;
}
export function normalize(v: Vec2f): Vec2f { return v / directionLength(length(v)); }
export function normalize(v: Vec3f): Vec3f { return v / directionLength(length(v)); }
export function normalize(v: Vec4f): Vec4f { return v / directionLength(length(v)); }

export function reflect(e1: Vec2f, e2: Vec2f): Vec2f { return e1 - 2.0 * dot(e2, e1) * e2; }
export function reflect(e1: Vec3f, e2: Vec3f): Vec3f { return e1 - 2.0 * dot(e2, e1) * e2; }
export function reflect(e1: Vec4f, e2: Vec4f): Vec4f { return e1 - 2.0 * dot(e2, e1) * e2; }

function refractK(cosine: float32, eta: float32): float32 {
	return 1.0 - eta * eta * (1.0 - cosine * cosine);
}
export function refract(e1: Vec2f, e2: Vec2f, eta: float32): Vec2f {
	const k = refractK(dot(e2, e1), eta);
	return k < 0.0 ? vec2f(0.0) : eta * e1 - (eta * dot(e2, e1) + sqrt(k)) * e2;
}
export function refract(e1: Vec3f, e2: Vec3f, eta: float32): Vec3f {
	const k = refractK(dot(e2, e1), eta);
	return k < 0.0 ? vec3f(0.0) : eta * e1 - (eta * dot(e2, e1) + sqrt(k)) * e2;
}
export function refract(e1: Vec4f, e2: Vec4f, eta: float32): Vec4f {
	const k = refractK(dot(e2, e1), eta);
	return k < 0.0 ? vec4f(0.0) : eta * e1 - (eta * dot(e2, e1) + sqrt(k)) * e2;
}

export function faceForward(e1: Vec2f, e2: Vec2f, e3: Vec2f): Vec2f {
	return dot(e2, e3) < 0.0 ? e1 : -e1;
}
export function faceForward(e1: Vec3f, e2: Vec3f, e3: Vec3f): Vec3f {
	return dot(e2, e3) < 0.0 ? e1 : -e1;
}
export function faceForward(e1: Vec4f, e2: Vec4f, e3: Vec4f): Vec4f {
	return dot(e2, e3) < 0.0 ? e1 : -e1;
}
