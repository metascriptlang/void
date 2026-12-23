import {
	bitsToFloat,
	floatToBits,
	halfBits,
	halfValue,
	highestBit,
	int32Bits,
	lowestBit,
	packedSnorm,
	packedUnorm,
	snorm,
	uint32Bits,
	unorm,
} from "./std/bits";
import { min } from "./std/commonMath";
import { Vec2f, Vec3f, Vec4f } from "./std/floatVectors";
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
} from "./std/vectors";

export { Vec2f, Vec3f, Vec4f } from "./std/floatVectors";
export {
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
} from "./std/vectors";
export {
	cross,
	distance,
	dot,
	faceForward,
	length,
	normalize,
	reflect,
	refract,
} from "./std/vectorAlgebra";
export {
	Mat2x2f,
	Mat2x3f,
	Mat2x4f,
	Mat3x2f,
	Mat3x3f,
	Mat3x4f,
	Mat4x2f,
	Mat4x3f,
	Mat4x4f,
	determinant,
	inverse,
	mat2x2f,
	mat2x3f,
	mat2x4f,
	mat3x2f,
	mat3x3f,
	mat3x4f,
	mat4x2f,
	mat4x3f,
	mat4x4f,
	transpose,
	upperLeft3x3,
} from "./std/matrices";
export {
	abs,
	ceil,
	clamp,
	floor,
	fma,
	fract,
	max,
	min,
	mix,
	round,
	saturate,
	sign,
	smoothstep,
	step,
	trunc,
} from "./std/commonMath";
export {
	acos,
	acosh,
	asin,
	asinh,
	atan,
	atan2,
	atanh,
	cos,
	cosh,
	degrees,
	radians,
	sin,
	sinh,
	tan,
	tanh,
} from "./std/trigonometry";
export { exp, exp2, inverseSqrt, log, log2, pow, sqrt } from "./std/exponential";
export {
	FrexpResultF32,
	FrexpResultVec2f,
	FrexpResultVec3f,
	FrexpResultVec4f,
	ModfResultF32,
	ModfResultVec2f,
	ModfResultVec3f,
	ModfResultVec4f,
	frexp,
	ldexp,
	modf,
} from "./std/floatParts";
export {
	dpdx,
	dpdxCoarse,
	dpdxFine,
	dpdy,
	dpdyCoarse,
	dpdyFine,
	fwidth,
	fwidthCoarse,
	fwidthFine,
} from "./std/derivatives";
export {
	Vec2b,
	Vec3b,
	Vec4b,
	all,
	any,
	eq,
	ge,
	gt,
	le,
	lt,
	ne,
	not,
	select,
	vec2b,
	vec3b,
	vec4b,
} from "./std/booleans";
export {
	access,
	binding,
	builtin,
	discard,
	feature,
	format,
	hook,
	interpolate,
	location,
	sampleType,
	samplerType,
} from "./std/entry";
export {
	AtomicExchangeI32,
	AtomicExchangeU32,
	AtomicI32,
	AtomicU32,
	atomicAdd,
	atomicAnd,
	atomicCompareExchangeWeak,
	atomicExchange,
	atomicLoad,
	atomicMax,
	atomicMin,
	atomicOr,
	atomicStore,
	atomicSub,
	atomicXor,
	storageBarrier,
	textureBarrier,
	workgroupBarrier,
	workgroupUniformLoad,
} from "./std/sharedMemory";
export {
	Sampler,
	SamplerComparison,
	StorageTexture1d,
	StorageTexture2d,
	StorageTexture2dArray,
	StorageTexture2dArrayI32,
	StorageTexture2dArrayU32,
	StorageTexture2dI32,
	StorageTexture2dU32,
	StorageTexture3d,
	StorageTexture3dI32,
	StorageTexture3dU32,
	Texture1d,
	Texture2d,
	Texture2dArray,
	Texture2dArrayI32,
	Texture2dArrayU32,
	Texture2dI32,
	Texture2dU32,
	Texture3d,
	Texture3dI32,
	Texture3dU32,
	TextureCube,
	TextureDepth2d,
	TextureDepth2dArray,
	TextureDepthCube,
	TextureMultisampled2d,
} from "./std/textures";
export {
	textureDimensions,
	textureLoad,
	textureNumSamples,
	textureStore,
} from "./std/textureAccess";
export {
	textureSample,
	textureSampleBias,
	textureSampleGrad,
	textureSampleLevel,
} from "./std/textureSample";
export { textureSampleCompare, textureSampleCompareLevel } from "./std/textureCompare";

// WGSL's integer bit builtins on one invocation. The core runs on uint32 bits; int32 goes
// through int32Bits and uint32Bits, as WGSL's i32 and u32 share their bits.
export function countOneBits(x: uint32): uint32 {
	let rest = x;
	let n: uint32 = 0;
	while (rest != 0) {
		n += rest & 1;
		rest = rest >> 1;
	}
	return n;
}

export function reverseBits(x: uint32): uint32 {
	let rest = x;
	let r: uint32 = 0;
	for (let i = 0; i < 32; i++) {
		r = (r << 1) | (rest & 1);
		rest = rest >> 1;
	}
	return r;
}

// WGSL: the highest 0 bit of a negative i32, and -1 (all ones as u32) when no bit qualifies.
export function firstLeadingBit(x: uint32): uint32 {
	const at = highestBit(x);
	return at < 0 ? 0xFFFFFFFF : at as uint32;
}

export function firstLeadingBit(x: int32): int32 {
	return highestBit((x < 0 ? -(x + 1) : x) as uint32);
}

export function firstTrailingBit(x: uint32): uint32 {
	const at = lowestBit(x);
	return at < 0 ? 0xFFFFFFFF : at as uint32;
}

export function firstTrailingBit(x: int32): int32 { return lowestBit(uint32Bits(x)); }

// The WGSL specification's extractBits and insertBits: offset and count clamp to the 32 bits.
export function extractBits(e: uint32, offset: uint32, count: uint32): uint32 {
	const o = min(offset, 32);
	const c = min(count, 32 - o);
	if (c == 0) { return 0; }
	return (e << (32 - c - o)) >> (32 - c);
}

export function extractBits(e: int32, offset: uint32, count: uint32): int32 {
	const o = min(offset, 32);
	const c = min(count, 32 - o);
	if (c == 0) { return 0; }
	const bits = extractBits(uint32Bits(e), o, c);
	const negative = ((bits >> (c - 1)) & 1) == 1;
	return int32Bits(negative && c < 32 ? bits | (0xFFFFFFFF << c) : bits);
}

export function insertBits(e: uint32, newBits: uint32, offset: uint32, count: uint32): uint32 {
	const o = min(offset, 32);
	const c = min(count, 32 - o);
	if (c == 0) { return e; }
	const mask = (0xFFFFFFFF >> (32 - c)) << o;
	return (e & ~mask) | ((newBits << o) & mask);
}

export function insertBits(e: int32, newBits: int32, offset: uint32, count: uint32): int32 {
	return int32Bits(insertBits(uint32Bits(e), uint32Bits(newBits), offset, count));
}

export function countOneBits(x: int32): int32 { return int32Bits(countOneBits(uint32Bits(x))); }
export function reverseBits(x: int32): int32 { return int32Bits(reverseBits(uint32Bits(x))); }

export function countOneBits(v: Vec2u): Vec2u {
	return vec2u(countOneBits(v.x), countOneBits(v.y));
}
export function reverseBits(v: Vec2u): Vec2u {
	return vec2u(reverseBits(v.x), reverseBits(v.y));
}
export function firstLeadingBit(v: Vec2u): Vec2u {
	return vec2u(firstLeadingBit(v.x), firstLeadingBit(v.y));
}
export function firstTrailingBit(v: Vec2u): Vec2u {
	return vec2u(firstTrailingBit(v.x), firstTrailingBit(v.y));
}
export function extractBits(e: Vec2u, offset: uint32, count: uint32): Vec2u {
	return vec2u(extractBits(e.x, offset, count), extractBits(e.y, offset, count));
}
export function insertBits(e: Vec2u, newBits: Vec2u, offset: uint32, count: uint32): Vec2u {
	return vec2u(insertBits(e.x, newBits.x, offset, count),
		insertBits(e.y, newBits.y, offset, count));
}
export function countOneBits(v: Vec3u): Vec3u {
	return vec3u(countOneBits(v.x), countOneBits(v.y), countOneBits(v.z));
}
export function reverseBits(v: Vec3u): Vec3u {
	return vec3u(reverseBits(v.x), reverseBits(v.y), reverseBits(v.z));
}
export function firstLeadingBit(v: Vec3u): Vec3u {
	return vec3u(firstLeadingBit(v.x), firstLeadingBit(v.y), firstLeadingBit(v.z));
}
export function firstTrailingBit(v: Vec3u): Vec3u {
	return vec3u(firstTrailingBit(v.x), firstTrailingBit(v.y), firstTrailingBit(v.z));
}
export function extractBits(e: Vec3u, offset: uint32, count: uint32): Vec3u {
	return vec3u(
		extractBits(e.x, offset, count),
		extractBits(e.y, offset, count),
		extractBits(e.z, offset, count)
	);
}
export function insertBits(e: Vec3u, newBits: Vec3u, offset: uint32, count: uint32): Vec3u {
	return vec3u(
		insertBits(e.x, newBits.x, offset, count),
		insertBits(e.y, newBits.y, offset, count),
		insertBits(e.z, newBits.z, offset, count)
	);
}
export function countOneBits(v: Vec4u): Vec4u {
	return vec4u(countOneBits(v.x), countOneBits(v.y), countOneBits(v.z), countOneBits(v.w));
}
export function reverseBits(v: Vec4u): Vec4u {
	return vec4u(reverseBits(v.x), reverseBits(v.y), reverseBits(v.z), reverseBits(v.w));
}
export function firstLeadingBit(v: Vec4u): Vec4u {
	return vec4u(
		firstLeadingBit(v.x),
		firstLeadingBit(v.y),
		firstLeadingBit(v.z),
		firstLeadingBit(v.w)
	);
}
export function firstTrailingBit(v: Vec4u): Vec4u {
	return vec4u(
		firstTrailingBit(v.x),
		firstTrailingBit(v.y),
		firstTrailingBit(v.z),
		firstTrailingBit(v.w)
	);
}
export function extractBits(e: Vec4u, offset: uint32, count: uint32): Vec4u {
	return vec4u(
		extractBits(e.x, offset, count),
		extractBits(e.y, offset, count),
		extractBits(e.z, offset, count),
		extractBits(e.w, offset, count)
	);
}
export function insertBits(e: Vec4u, newBits: Vec4u, offset: uint32, count: uint32): Vec4u {
	return vec4u(
		insertBits(e.x, newBits.x, offset, count),
		insertBits(e.y, newBits.y, offset, count),
		insertBits(e.z, newBits.z, offset, count),
		insertBits(e.w, newBits.w, offset, count)
	);
}
export function countOneBits(v: Vec2i): Vec2i {
	return vec2i(countOneBits(v.x), countOneBits(v.y));
}
export function reverseBits(v: Vec2i): Vec2i {
	return vec2i(reverseBits(v.x), reverseBits(v.y));
}
export function firstLeadingBit(v: Vec2i): Vec2i {
	return vec2i(firstLeadingBit(v.x), firstLeadingBit(v.y));
}
export function firstTrailingBit(v: Vec2i): Vec2i {
	return vec2i(firstTrailingBit(v.x), firstTrailingBit(v.y));
}
export function extractBits(e: Vec2i, offset: uint32, count: uint32): Vec2i {
	return vec2i(extractBits(e.x, offset, count), extractBits(e.y, offset, count));
}
export function insertBits(e: Vec2i, newBits: Vec2i, offset: uint32, count: uint32): Vec2i {
	return vec2i(insertBits(e.x, newBits.x, offset, count),
		insertBits(e.y, newBits.y, offset, count));
}
export function countOneBits(v: Vec3i): Vec3i {
	return vec3i(countOneBits(v.x), countOneBits(v.y), countOneBits(v.z));
}
export function reverseBits(v: Vec3i): Vec3i {
	return vec3i(reverseBits(v.x), reverseBits(v.y), reverseBits(v.z));
}
export function firstLeadingBit(v: Vec3i): Vec3i {
	return vec3i(firstLeadingBit(v.x), firstLeadingBit(v.y), firstLeadingBit(v.z));
}
export function firstTrailingBit(v: Vec3i): Vec3i {
	return vec3i(firstTrailingBit(v.x), firstTrailingBit(v.y), firstTrailingBit(v.z));
}
export function extractBits(e: Vec3i, offset: uint32, count: uint32): Vec3i {
	return vec3i(
		extractBits(e.x, offset, count),
		extractBits(e.y, offset, count),
		extractBits(e.z, offset, count)
	);
}
export function insertBits(e: Vec3i, newBits: Vec3i, offset: uint32, count: uint32): Vec3i {
	return vec3i(
		insertBits(e.x, newBits.x, offset, count),
		insertBits(e.y, newBits.y, offset, count),
		insertBits(e.z, newBits.z, offset, count)
	);
}
export function countOneBits(v: Vec4i): Vec4i {
	return vec4i(countOneBits(v.x), countOneBits(v.y), countOneBits(v.z), countOneBits(v.w));
}
export function reverseBits(v: Vec4i): Vec4i {
	return vec4i(reverseBits(v.x), reverseBits(v.y), reverseBits(v.z), reverseBits(v.w));
}
export function firstLeadingBit(v: Vec4i): Vec4i {
	return vec4i(
		firstLeadingBit(v.x),
		firstLeadingBit(v.y),
		firstLeadingBit(v.z),
		firstLeadingBit(v.w)
	);
}
export function firstTrailingBit(v: Vec4i): Vec4i {
	return vec4i(
		firstTrailingBit(v.x),
		firstTrailingBit(v.y),
		firstTrailingBit(v.z),
		firstTrailingBit(v.w)
	);
}
export function extractBits(e: Vec4i, offset: uint32, count: uint32): Vec4i {
	return vec4i(
		extractBits(e.x, offset, count),
		extractBits(e.y, offset, count),
		extractBits(e.z, offset, count),
		extractBits(e.w, offset, count)
	);
}
export function insertBits(e: Vec4i, newBits: Vec4i, offset: uint32, count: uint32): Vec4i {
	return vec4i(
		insertBits(e.x, newBits.x, offset, count),
		insertBits(e.y, newBits.y, offset, count),
		insertBits(e.z, newBits.z, offset, count),
		insertBits(e.w, newBits.w, offset, count)
	);
}

// WGSL's countLeadingZeros and countTrailingZeros: the full 32 for a zero, where firstLeadingBit
// and firstTrailingBit answer -1.
export function countLeadingZeros(x: uint32): uint32 { return (31 - highestBit(x)) as uint32; }
export function countLeadingZeros(x: int32): int32 {
	return int32Bits(countLeadingZeros(uint32Bits(x)));
}
export function countTrailingZeros(x: uint32): uint32 {
	return x == 0 ? 32 : lowestBit(x) as uint32;
}
export function countTrailingZeros(x: int32): int32 {
	return int32Bits(countTrailingZeros(uint32Bits(x)));
}
export function countLeadingZeros(v: Vec2u): Vec2u {
	return vec2u(countLeadingZeros(v.x), countLeadingZeros(v.y));
}
export function countLeadingZeros(v: Vec3u): Vec3u {
	return vec3u(countLeadingZeros(v.x), countLeadingZeros(v.y), countLeadingZeros(v.z));
}
export function countLeadingZeros(v: Vec4u): Vec4u {
	return vec4u(countLeadingZeros(v.x), countLeadingZeros(v.y), countLeadingZeros(v.z),
		countLeadingZeros(v.w));
}
export function countLeadingZeros(v: Vec2i): Vec2i {
	return vec2i(countLeadingZeros(v.x), countLeadingZeros(v.y));
}
export function countLeadingZeros(v: Vec3i): Vec3i {
	return vec3i(countLeadingZeros(v.x), countLeadingZeros(v.y), countLeadingZeros(v.z));
}
export function countLeadingZeros(v: Vec4i): Vec4i {
	return vec4i(countLeadingZeros(v.x), countLeadingZeros(v.y), countLeadingZeros(v.z),
		countLeadingZeros(v.w));
}
export function countTrailingZeros(v: Vec2u): Vec2u {
	return vec2u(countTrailingZeros(v.x), countTrailingZeros(v.y));
}
export function countTrailingZeros(v: Vec3u): Vec3u {
	return vec3u(countTrailingZeros(v.x), countTrailingZeros(v.y), countTrailingZeros(v.z));
}
export function countTrailingZeros(v: Vec4u): Vec4u {
	return vec4u(countTrailingZeros(v.x), countTrailingZeros(v.y), countTrailingZeros(v.z),
		countTrailingZeros(v.w));
}
export function countTrailingZeros(v: Vec2i): Vec2i {
	return vec2i(countTrailingZeros(v.x), countTrailingZeros(v.y));
}
export function countTrailingZeros(v: Vec3i): Vec3i {
	return vec3i(countTrailingZeros(v.x), countTrailingZeros(v.y), countTrailingZeros(v.z));
}
export function countTrailingZeros(v: Vec4i): Vec4i {
	return vec4i(countTrailingZeros(v.x), countTrailingZeros(v.y), countTrailingZeros(v.z),
		countTrailingZeros(v.w));
}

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
