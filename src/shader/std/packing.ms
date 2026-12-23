import {
	bitsToFloat,
	floatToBits,
	halfBits,
	halfValue,
	int32Bits,
	packedSnorm,
	packedUnorm,
	snorm,
	uint32Bits,
	unorm,
} from "./bits";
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

// WGSL's bitcast<T>(e) by source and target scalar, in TypeGPU's names.
export function bitcastF32toU32(x: float32): uint32 { return floatToBits(x); }
export function bitcastF32toI32(x: float32): int32 { return int32Bits(floatToBits(x)); }
export function bitcastI32toF32(x: int32): float32 { return bitsToFloat(uint32Bits(x)); }
export function bitcastI32toU32(x: int32): uint32 { return uint32Bits(x); }
export function bitcastU32toF32(x: uint32): float32 { return bitsToFloat(x); }
export function bitcastU32toI32(x: uint32): int32 { return int32Bits(x); }
export function bitcastF32toU32(v: Vec2f): Vec2u {
	return vec2u(bitcastF32toU32(v.x), bitcastF32toU32(v.y));
}
export function bitcastF32toU32(v: Vec3f): Vec3u {
	return vec3u(bitcastF32toU32(v.x), bitcastF32toU32(v.y), bitcastF32toU32(v.z));
}
export function bitcastF32toU32(v: Vec4f): Vec4u {
	return vec4u(bitcastF32toU32(v.x), bitcastF32toU32(v.y), bitcastF32toU32(v.z),
		bitcastF32toU32(v.w));
}
export function bitcastF32toI32(v: Vec2f): Vec2i {
	return vec2i(bitcastF32toI32(v.x), bitcastF32toI32(v.y));
}
export function bitcastF32toI32(v: Vec3f): Vec3i {
	return vec3i(bitcastF32toI32(v.x), bitcastF32toI32(v.y), bitcastF32toI32(v.z));
}
export function bitcastF32toI32(v: Vec4f): Vec4i {
	return vec4i(bitcastF32toI32(v.x), bitcastF32toI32(v.y), bitcastF32toI32(v.z),
		bitcastF32toI32(v.w));
}
export function bitcastI32toF32(v: Vec2i): Vec2f {
	return vec2f(bitcastI32toF32(v.x), bitcastI32toF32(v.y));
}
export function bitcastI32toF32(v: Vec3i): Vec3f {
	return vec3f(bitcastI32toF32(v.x), bitcastI32toF32(v.y), bitcastI32toF32(v.z));
}
export function bitcastI32toF32(v: Vec4i): Vec4f {
	return vec4f(bitcastI32toF32(v.x), bitcastI32toF32(v.y), bitcastI32toF32(v.z),
		bitcastI32toF32(v.w));
}
export function bitcastI32toU32(v: Vec2i): Vec2u {
	return vec2u(bitcastI32toU32(v.x), bitcastI32toU32(v.y));
}
export function bitcastI32toU32(v: Vec3i): Vec3u {
	return vec3u(bitcastI32toU32(v.x), bitcastI32toU32(v.y), bitcastI32toU32(v.z));
}
export function bitcastI32toU32(v: Vec4i): Vec4u {
	return vec4u(bitcastI32toU32(v.x), bitcastI32toU32(v.y), bitcastI32toU32(v.z),
		bitcastI32toU32(v.w));
}
export function bitcastU32toF32(v: Vec2u): Vec2f {
	return vec2f(bitcastU32toF32(v.x), bitcastU32toF32(v.y));
}
export function bitcastU32toF32(v: Vec3u): Vec3f {
	return vec3f(bitcastU32toF32(v.x), bitcastU32toF32(v.y), bitcastU32toF32(v.z));
}
export function bitcastU32toF32(v: Vec4u): Vec4f {
	return vec4f(bitcastU32toF32(v.x), bitcastU32toF32(v.y), bitcastU32toF32(v.z),
		bitcastU32toF32(v.w));
}
export function bitcastU32toI32(v: Vec2u): Vec2i {
	return vec2i(bitcastU32toI32(v.x), bitcastU32toI32(v.y));
}
export function bitcastU32toI32(v: Vec3u): Vec3i {
	return vec3i(bitcastU32toI32(v.x), bitcastU32toI32(v.y), bitcastU32toI32(v.z));
}
export function bitcastU32toI32(v: Vec4u): Vec4i {
	return vec4i(bitcastU32toI32(v.x), bitcastU32toI32(v.y), bitcastU32toI32(v.z),
		bitcastU32toI32(v.w));
}

export function pack4x8unorm(e: Vec4f): uint32 {
	return packedUnorm(e.x, 255.0) | (packedUnorm(e.y, 255.0) << 8) |
		(packedUnorm(e.z, 255.0) << 16) | (packedUnorm(e.w, 255.0) << 24);
}

export function pack4x8snorm(e: Vec4f): uint32 {
	return packedSnorm(e.x, 127.0, 0xFF) | (packedSnorm(e.y, 127.0, 0xFF) << 8) |
		(packedSnorm(e.z, 127.0, 0xFF) << 16) | (packedSnorm(e.w, 127.0, 0xFF) << 24);
}

export function pack2x16unorm(e: Vec2f): uint32 {
	return packedUnorm(e.x, 65535.0) | (packedUnorm(e.y, 65535.0) << 16);
}

export function pack2x16snorm(e: Vec2f): uint32 {
	return packedSnorm(e.x, 32767.0, 0xFFFF) | (packedSnorm(e.y, 32767.0, 0xFFFF) << 16);
}

export function unpack4x8unorm(e: uint32): Vec4f {
	return vec4f(unorm(e, 8, 0), unorm(e, 8, 8), unorm(e, 8, 16), unorm(e, 8, 24));
}

export function unpack4x8snorm(e: uint32): Vec4f {
	return vec4f(snorm(e, 8, 0), snorm(e, 8, 8), snorm(e, 8, 16), snorm(e, 8, 24));
}

export function unpack2x16unorm(e: uint32): Vec2f {
	return vec2f(unorm(e, 16, 0), unorm(e, 16, 16));
}

export function unpack2x16snorm(e: uint32): Vec2f {
	return vec2f(snorm(e, 16, 0), snorm(e, 16, 16));
}

export function pack2x16float(e: Vec2f): uint32 { return halfBits(e.x) | (halfBits(e.y) << 16); }

export function unpack2x16float(e: uint32): Vec2f {
	return vec2f(halfValue(e & 0xFFFF), halfValue(e >> 16));
}
