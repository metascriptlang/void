import { highestBit, int32Bits, lowestBit, uint32Bits } from "./bits";
import { min } from "./commonMath";
import {
	Vec2i,
	Vec2u,
	Vec3i,
	Vec3u,
	Vec4i,
	Vec4u,
	vec2i,
	vec2u,
	vec3i,
	vec3u,
	vec4i,
	vec4u,
} from "./vectors";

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
