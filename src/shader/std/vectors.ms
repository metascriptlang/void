import { int32Bits, int32Of, uint32Bits } from "./bits";
import { Vec2f, Vec3f, Vec4f } from "./floatVectors";

export struct Vec2i {
	x: int32;
	y: int32;
}

export struct Vec3i {
	x: int32;
	y: int32;
	z: int32;
	get xy(): Vec2i { return { x: this.x, y: this.y }; }
}

export struct Vec4i {
	x: int32;
	y: int32;
	z: int32;
	w: int32;
	get xy(): Vec2i { return { x: this.x, y: this.y }; }
	get xyz(): Vec3i { return { x: this.x, y: this.y, z: this.z }; }
}

export struct Vec2u {
	x: uint32;
	y: uint32;
}

export struct Vec3u {
	x: uint32;
	y: uint32;
	z: uint32;
	get xy(): Vec2u { return { x: this.x, y: this.y }; }
}

export struct Vec4u {
	x: uint32;
	y: uint32;
	z: uint32;
	w: uint32;
	get xy(): Vec2u { return { x: this.x, y: this.y }; }
	get xyz(): Vec3u { return { x: this.x, y: this.y, z: this.z }; }
}

@inline export function vec2f(x: float32, y: float32): Vec2f { return { x, y }; }
export function vec2f(s: float32): Vec2f { return { x: s, y: s }; }
export function vec2f(v: Vec2i): Vec2f { return { x: v.x as float32, y: v.y as float32 }; }
export function vec2f(v: Vec2u): Vec2f { return { x: v.x as float32, y: v.y as float32 }; }
@inline export function vec3f(x: float32, y: float32, z: float32): Vec3f { return { x, y, z }; }
export function vec3f(s: float32): Vec3f { return { x: s, y: s, z: s }; }
export function vec3f(v: Vec2f, z: float32): Vec3f { return { x: v.x, y: v.y, z }; }
export function vec3f(v: Vec3i): Vec3f {
	return vec3f(v.x as float32, v.y as float32, v.z as float32);
}
export function vec3f(v: Vec3u): Vec3f {
	return vec3f(v.x as float32, v.y as float32, v.z as float32);
}
@inline export function vec4f(x: float32, y: float32, z: float32, w: float32): Vec4f {
	return { x, y, z, w };
}
export function vec4f(s: float32): Vec4f { return { x: s, y: s, z: s, w: s }; }
export function vec4f(v: Vec3f, w: float32): Vec4f { return { x: v.x, y: v.y, z: v.z, w }; }
export function vec4f(v: Vec2f, z: float32, w: float32): Vec4f { return { x: v.x, y: v.y, z, w }; }
export function vec4f(a: Vec2f, b: Vec2f): Vec4f { return { x: a.x, y: a.y, z: b.x, w: b.y }; }
export function vec4f(v: Vec4i): Vec4f {
	return vec4f(v.x as float32, v.y as float32, v.z as float32, v.w as float32);
}
export function vec4f(v: Vec4u): Vec4f {
	return vec4f(v.x as float32, v.y as float32, v.z as float32, v.w as float32);
}

export function vec2i(x: int32, y: int32): Vec2i { return { x, y }; }
export function vec2i(v: Vec2f): Vec2i { return { x: int32Of(v.x), y: int32Of(v.y) }; }
export function vec2i(v: Vec2u): Vec2i { return { x: int32Bits(v.x), y: int32Bits(v.y) }; }
export function vec3i(x: int32, y: int32, z: int32): Vec3i { return { x, y, z }; }
export function vec3i(v: Vec3f): Vec3i { return vec3i(int32Of(v.x), int32Of(v.y), int32Of(v.z)); }
export function vec3i(v: Vec3u): Vec3i {
	return vec3i(int32Bits(v.x), int32Bits(v.y), int32Bits(v.z));
}
export function vec4i(x: int32, y: int32, z: int32, w: int32): Vec4i { return { x, y, z, w }; }
export function vec4i(v: Vec4f): Vec4i {
	return vec4i(int32Of(v.x), int32Of(v.y), int32Of(v.z), int32Of(v.w));
}
export function vec4i(v: Vec4u): Vec4i {
	return vec4i(int32Bits(v.x), int32Bits(v.y), int32Bits(v.z), int32Bits(v.w));
}
export function vec2u(x: uint32, y: uint32): Vec2u { return { x, y }; }
export function vec2u(v: Vec2i): Vec2u { return { x: uint32Bits(v.x), y: uint32Bits(v.y) }; }
export function vec3u(x: uint32, y: uint32, z: uint32): Vec3u { return { x, y, z }; }
export function vec3u(v: Vec3i): Vec3u {
	return vec3u(uint32Bits(v.x), uint32Bits(v.y), uint32Bits(v.z));
}
export function vec4u(x: uint32, y: uint32, z: uint32, w: uint32): Vec4u { return { x, y, z, w }; }
export function vec4u(v: Vec4i): Vec4u {
	return vec4u(uint32Bits(v.x), uint32Bits(v.y), uint32Bits(v.z), uint32Bits(v.w));
}
