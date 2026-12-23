import { Compare, Wrap } from "../gpu/state";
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
import { abs, min } from "./std/commonMath";
import { Vec2f, Vec3f, Vec4f } from "./std/floatVectors";
import {
	checkedLayer,
	depthPasses,
	sliceTexels,
	texelFirst,
	texelIndex,
	wrapped,
} from "./std/texels";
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

// WGSL's derivatives, taken across a fragment quad. Like TypeGPU's, they have no CPU meaning.
export function dpdx(v: float32): float32 { unreachable("dpdx: only a GPU fragment has one"); }
export function dpdx(v: Vec2f): Vec2f { unreachable("dpdx: only a GPU fragment has one"); }
export function dpdx(v: Vec3f): Vec3f { unreachable("dpdx: only a GPU fragment has one"); }
export function dpdx(v: Vec4f): Vec4f { unreachable("dpdx: only a GPU fragment has one"); }
export function dpdy(v: float32): float32 { unreachable("dpdy: only a GPU fragment has one"); }
export function dpdy(v: Vec2f): Vec2f { unreachable("dpdy: only a GPU fragment has one"); }
export function dpdy(v: Vec3f): Vec3f { unreachable("dpdy: only a GPU fragment has one"); }
export function dpdy(v: Vec4f): Vec4f { unreachable("dpdy: only a GPU fragment has one"); }
export function fwidth(v: float32): float32 { unreachable("fwidth: only a GPU fragment has one"); }
export function fwidth(v: Vec2f): Vec2f { unreachable("fwidth: only a GPU fragment has one"); }
export function fwidth(v: Vec3f): Vec3f { unreachable("fwidth: only a GPU fragment has one"); }
export function fwidth(v: Vec4f): Vec4f { unreachable("fwidth: only a GPU fragment has one"); }

// The coarse and fine derivatives: a fragment quad's too, so they have no CPU meaning either.
export function dpdxCoarse(v: float32): float32 {
	unreachable("dpdxCoarse: only a GPU fragment has one");
}
export function dpdxCoarse(v: Vec2f): Vec2f {
	unreachable("dpdxCoarse: only a GPU fragment has one");
}
export function dpdxCoarse(v: Vec3f): Vec3f {
	unreachable("dpdxCoarse: only a GPU fragment has one");
}
export function dpdxCoarse(v: Vec4f): Vec4f {
	unreachable("dpdxCoarse: only a GPU fragment has one");
}
export function dpdxFine(v: float32): float32 {
	unreachable("dpdxFine: only a GPU fragment has one");
}
export function dpdxFine(v: Vec2f): Vec2f { unreachable("dpdxFine: only a GPU fragment has one"); }
export function dpdxFine(v: Vec3f): Vec3f { unreachable("dpdxFine: only a GPU fragment has one"); }
export function dpdxFine(v: Vec4f): Vec4f { unreachable("dpdxFine: only a GPU fragment has one"); }
export function dpdyCoarse(v: float32): float32 {
	unreachable("dpdyCoarse: only a GPU fragment has one");
}
export function dpdyCoarse(v: Vec2f): Vec2f {
	unreachable("dpdyCoarse: only a GPU fragment has one");
}
export function dpdyCoarse(v: Vec3f): Vec3f {
	unreachable("dpdyCoarse: only a GPU fragment has one");
}
export function dpdyCoarse(v: Vec4f): Vec4f {
	unreachable("dpdyCoarse: only a GPU fragment has one");
}
export function dpdyFine(v: float32): float32 {
	unreachable("dpdyFine: only a GPU fragment has one");
}
export function dpdyFine(v: Vec2f): Vec2f { unreachable("dpdyFine: only a GPU fragment has one"); }
export function dpdyFine(v: Vec3f): Vec3f { unreachable("dpdyFine: only a GPU fragment has one"); }
export function dpdyFine(v: Vec4f): Vec4f { unreachable("dpdyFine: only a GPU fragment has one"); }
export function fwidthCoarse(v: float32): float32 {
	unreachable("fwidthCoarse: only a GPU fragment has one");
}
export function fwidthCoarse(v: Vec2f): Vec2f {
	unreachable("fwidthCoarse: only a GPU fragment has one");
}
export function fwidthCoarse(v: Vec3f): Vec3f {
	unreachable("fwidthCoarse: only a GPU fragment has one");
}
export function fwidthCoarse(v: Vec4f): Vec4f {
	unreachable("fwidthCoarse: only a GPU fragment has one");
}
export function fwidthFine(v: float32): float32 {
	unreachable("fwidthFine: only a GPU fragment has one");
}
export function fwidthFine(v: Vec2f): Vec2f {
	unreachable("fwidthFine: only a GPU fragment has one");
}
export function fwidthFine(v: Vec3f): Vec3f {
	unreachable("fwidthFine: only a GPU fragment has one");
}
export function fwidthFine(v: Vec4f): Vec4f {
	unreachable("fwidthFine: only a GPU fragment has one");
}

// WGSL's boolean vectors, and the componentwise tests and selects that make and take them.
export struct Vec2b {
	x: boolean;
	y: boolean;
}

export struct Vec3b {
	x: boolean;
	y: boolean;
	z: boolean;
}

export struct Vec4b {
	x: boolean;
	y: boolean;
	z: boolean;
	w: boolean;
}

export function vec2b(x: boolean, y: boolean): Vec2b { return { x, y }; }
export function vec3b(x: boolean, y: boolean, z: boolean): Vec3b { return { x, y, z }; }
export function vec4b(x: boolean, y: boolean, z: boolean, w: boolean): Vec4b {
	return { x, y, z, w };
}

export function eq(a: Vec2f, b: Vec2f): Vec2b { return { x: a.x == b.x, y: a.y == b.y }; }
export function eq(a: Vec3f, b: Vec3f): Vec3b {
	return { x: a.x == b.x, y: a.y == b.y, z: a.z == b.z };
}
export function eq(a: Vec4f, b: Vec4f): Vec4b {
	return { x: a.x == b.x, y: a.y == b.y, z: a.z == b.z, w: a.w == b.w };
}
export function eq(a: Vec2i, b: Vec2i): Vec2b { return { x: a.x == b.x, y: a.y == b.y }; }
export function eq(a: Vec3i, b: Vec3i): Vec3b {
	return { x: a.x == b.x, y: a.y == b.y, z: a.z == b.z };
}
export function eq(a: Vec4i, b: Vec4i): Vec4b {
	return { x: a.x == b.x, y: a.y == b.y, z: a.z == b.z, w: a.w == b.w };
}
export function eq(a: Vec2u, b: Vec2u): Vec2b { return { x: a.x == b.x, y: a.y == b.y }; }
export function eq(a: Vec3u, b: Vec3u): Vec3b {
	return { x: a.x == b.x, y: a.y == b.y, z: a.z == b.z };
}
export function eq(a: Vec4u, b: Vec4u): Vec4b {
	return { x: a.x == b.x, y: a.y == b.y, z: a.z == b.z, w: a.w == b.w };
}

export function ne(a: Vec2f, b: Vec2f): Vec2b { return { x: a.x != b.x, y: a.y != b.y }; }
export function ne(a: Vec3f, b: Vec3f): Vec3b {
	return { x: a.x != b.x, y: a.y != b.y, z: a.z != b.z };
}
export function ne(a: Vec4f, b: Vec4f): Vec4b {
	return { x: a.x != b.x, y: a.y != b.y, z: a.z != b.z, w: a.w != b.w };
}
export function ne(a: Vec2i, b: Vec2i): Vec2b { return { x: a.x != b.x, y: a.y != b.y }; }
export function ne(a: Vec3i, b: Vec3i): Vec3b {
	return { x: a.x != b.x, y: a.y != b.y, z: a.z != b.z };
}
export function ne(a: Vec4i, b: Vec4i): Vec4b {
	return { x: a.x != b.x, y: a.y != b.y, z: a.z != b.z, w: a.w != b.w };
}
export function ne(a: Vec2u, b: Vec2u): Vec2b { return { x: a.x != b.x, y: a.y != b.y }; }
export function ne(a: Vec3u, b: Vec3u): Vec3b {
	return { x: a.x != b.x, y: a.y != b.y, z: a.z != b.z };
}
export function ne(a: Vec4u, b: Vec4u): Vec4b {
	return { x: a.x != b.x, y: a.y != b.y, z: a.z != b.z, w: a.w != b.w };
}

export function lt(a: Vec2f, b: Vec2f): Vec2b { return { x: a.x < b.x, y: a.y < b.y }; }
export function lt(a: Vec3f, b: Vec3f): Vec3b {
	return { x: a.x < b.x, y: a.y < b.y, z: a.z < b.z };
}
export function lt(a: Vec4f, b: Vec4f): Vec4b {
	return { x: a.x < b.x, y: a.y < b.y, z: a.z < b.z, w: a.w < b.w };
}
export function lt(a: Vec2i, b: Vec2i): Vec2b { return { x: a.x < b.x, y: a.y < b.y }; }
export function lt(a: Vec3i, b: Vec3i): Vec3b {
	return { x: a.x < b.x, y: a.y < b.y, z: a.z < b.z };
}
export function lt(a: Vec4i, b: Vec4i): Vec4b {
	return { x: a.x < b.x, y: a.y < b.y, z: a.z < b.z, w: a.w < b.w };
}
export function lt(a: Vec2u, b: Vec2u): Vec2b { return { x: a.x < b.x, y: a.y < b.y }; }
export function lt(a: Vec3u, b: Vec3u): Vec3b {
	return { x: a.x < b.x, y: a.y < b.y, z: a.z < b.z };
}
export function lt(a: Vec4u, b: Vec4u): Vec4b {
	return { x: a.x < b.x, y: a.y < b.y, z: a.z < b.z, w: a.w < b.w };
}

export function le(a: Vec2f, b: Vec2f): Vec2b { return { x: a.x <= b.x, y: a.y <= b.y }; }
export function le(a: Vec3f, b: Vec3f): Vec3b {
	return { x: a.x <= b.x, y: a.y <= b.y, z: a.z <= b.z };
}
export function le(a: Vec4f, b: Vec4f): Vec4b {
	return { x: a.x <= b.x, y: a.y <= b.y, z: a.z <= b.z, w: a.w <= b.w };
}
export function le(a: Vec2i, b: Vec2i): Vec2b { return { x: a.x <= b.x, y: a.y <= b.y }; }
export function le(a: Vec3i, b: Vec3i): Vec3b {
	return { x: a.x <= b.x, y: a.y <= b.y, z: a.z <= b.z };
}
export function le(a: Vec4i, b: Vec4i): Vec4b {
	return { x: a.x <= b.x, y: a.y <= b.y, z: a.z <= b.z, w: a.w <= b.w };
}
export function le(a: Vec2u, b: Vec2u): Vec2b { return { x: a.x <= b.x, y: a.y <= b.y }; }
export function le(a: Vec3u, b: Vec3u): Vec3b {
	return { x: a.x <= b.x, y: a.y <= b.y, z: a.z <= b.z };
}
export function le(a: Vec4u, b: Vec4u): Vec4b {
	return { x: a.x <= b.x, y: a.y <= b.y, z: a.z <= b.z, w: a.w <= b.w };
}

export function gt(a: Vec2f, b: Vec2f): Vec2b { return { x: a.x > b.x, y: a.y > b.y }; }
export function gt(a: Vec3f, b: Vec3f): Vec3b {
	return { x: a.x > b.x, y: a.y > b.y, z: a.z > b.z };
}
export function gt(a: Vec4f, b: Vec4f): Vec4b {
	return { x: a.x > b.x, y: a.y > b.y, z: a.z > b.z, w: a.w > b.w };
}
export function gt(a: Vec2i, b: Vec2i): Vec2b { return { x: a.x > b.x, y: a.y > b.y }; }
export function gt(a: Vec3i, b: Vec3i): Vec3b {
	return { x: a.x > b.x, y: a.y > b.y, z: a.z > b.z };
}
export function gt(a: Vec4i, b: Vec4i): Vec4b {
	return { x: a.x > b.x, y: a.y > b.y, z: a.z > b.z, w: a.w > b.w };
}
export function gt(a: Vec2u, b: Vec2u): Vec2b { return { x: a.x > b.x, y: a.y > b.y }; }
export function gt(a: Vec3u, b: Vec3u): Vec3b {
	return { x: a.x > b.x, y: a.y > b.y, z: a.z > b.z };
}
export function gt(a: Vec4u, b: Vec4u): Vec4b {
	return { x: a.x > b.x, y: a.y > b.y, z: a.z > b.z, w: a.w > b.w };
}

export function ge(a: Vec2f, b: Vec2f): Vec2b { return { x: a.x >= b.x, y: a.y >= b.y }; }
export function ge(a: Vec3f, b: Vec3f): Vec3b {
	return { x: a.x >= b.x, y: a.y >= b.y, z: a.z >= b.z };
}
export function ge(a: Vec4f, b: Vec4f): Vec4b {
	return { x: a.x >= b.x, y: a.y >= b.y, z: a.z >= b.z, w: a.w >= b.w };
}
export function ge(a: Vec2i, b: Vec2i): Vec2b { return { x: a.x >= b.x, y: a.y >= b.y }; }
export function ge(a: Vec3i, b: Vec3i): Vec3b {
	return { x: a.x >= b.x, y: a.y >= b.y, z: a.z >= b.z };
}
export function ge(a: Vec4i, b: Vec4i): Vec4b {
	return { x: a.x >= b.x, y: a.y >= b.y, z: a.z >= b.z, w: a.w >= b.w };
}
export function ge(a: Vec2u, b: Vec2u): Vec2b { return { x: a.x >= b.x, y: a.y >= b.y }; }
export function ge(a: Vec3u, b: Vec3u): Vec3b {
	return { x: a.x >= b.x, y: a.y >= b.y, z: a.z >= b.z };
}
export function ge(a: Vec4u, b: Vec4u): Vec4b {
	return { x: a.x >= b.x, y: a.y >= b.y, z: a.z >= b.z, w: a.w >= b.w };
}

export function any(v: Vec2b): boolean { return v.x || v.y; }
export function any(v: Vec3b): boolean { return v.x || v.y || v.z; }
export function any(v: Vec4b): boolean { return v.x || v.y || v.z || v.w; }
export function all(v: Vec2b): boolean { return v.x && v.y; }
export function all(v: Vec3b): boolean { return v.x && v.y && v.z; }
export function all(v: Vec4b): boolean { return v.x && v.y && v.z && v.w; }
export function not(v: boolean): boolean { return !v; }
export function not(v: Vec2b): Vec2b { return { x: !v.x, y: !v.y }; }
export function not(v: Vec3b): Vec3b { return { x: !v.x, y: !v.y, z: !v.z }; }
export function not(v: Vec4b): Vec4b { return { x: !v.x, y: !v.y, z: !v.z, w: !v.w }; }

// WGSL's operand order: the value when false comes first.
export function select(f: float32, t: float32, cond: boolean): float32 { return cond ? t : f; }
export function select(f: int32, t: int32, cond: boolean): int32 { return cond ? t : f; }
export function select(f: uint32, t: uint32, cond: boolean): uint32 { return cond ? t : f; }
export function select(f: boolean, t: boolean, cond: boolean): boolean { return cond ? t : f; }
export function select(f: Vec2f, t: Vec2f, cond: boolean): Vec2f { return cond ? t : f; }
export function select(f: Vec2f, t: Vec2f, cond: Vec2b): Vec2f {
	return { x: cond.x ? t.x : f.x, y: cond.y ? t.y : f.y };
}
export function select(f: Vec3f, t: Vec3f, cond: boolean): Vec3f { return cond ? t : f; }
export function select(f: Vec3f, t: Vec3f, cond: Vec3b): Vec3f {
	return { x: cond.x ? t.x : f.x, y: cond.y ? t.y : f.y, z: cond.z ? t.z : f.z };
}
export function select(f: Vec4f, t: Vec4f, cond: boolean): Vec4f { return cond ? t : f; }
export function select(f: Vec4f, t: Vec4f, cond: Vec4b): Vec4f {
	return {
		x: cond.x ? t.x : f.x,
		y: cond.y ? t.y : f.y,
		z: cond.z ? t.z : f.z,
		w: cond.w ? t.w : f.w,
	};
}
export function select(f: Vec2i, t: Vec2i, cond: boolean): Vec2i { return cond ? t : f; }
export function select(f: Vec2i, t: Vec2i, cond: Vec2b): Vec2i {
	return { x: cond.x ? t.x : f.x, y: cond.y ? t.y : f.y };
}
export function select(f: Vec3i, t: Vec3i, cond: boolean): Vec3i { return cond ? t : f; }
export function select(f: Vec3i, t: Vec3i, cond: Vec3b): Vec3i {
	return { x: cond.x ? t.x : f.x, y: cond.y ? t.y : f.y, z: cond.z ? t.z : f.z };
}
export function select(f: Vec4i, t: Vec4i, cond: boolean): Vec4i { return cond ? t : f; }
export function select(f: Vec4i, t: Vec4i, cond: Vec4b): Vec4i {
	return {
		x: cond.x ? t.x : f.x,
		y: cond.y ? t.y : f.y,
		z: cond.z ? t.z : f.z,
		w: cond.w ? t.w : f.w,
	};
}
export function select(f: Vec2u, t: Vec2u, cond: boolean): Vec2u { return cond ? t : f; }
export function select(f: Vec2u, t: Vec2u, cond: Vec2b): Vec2u {
	return { x: cond.x ? t.x : f.x, y: cond.y ? t.y : f.y };
}
export function select(f: Vec3u, t: Vec3u, cond: boolean): Vec3u { return cond ? t : f; }
export function select(f: Vec3u, t: Vec3u, cond: Vec3b): Vec3u {
	return { x: cond.x ? t.x : f.x, y: cond.y ? t.y : f.y, z: cond.z ? t.z : f.z };
}
export function select(f: Vec4u, t: Vec4u, cond: boolean): Vec4u { return cond ? t : f; }
export function select(f: Vec4u, t: Vec4u, cond: Vec4b): Vec4u {
	return {
		x: cond.x ? t.x : f.x,
		y: cond.y ? t.y : f.y,
		z: cond.z ? t.z : f.z,
		w: cond.w ? t.w : f.w,
	};
}
export function select(f: Vec2b, t: Vec2b, cond: boolean): Vec2b { return cond ? t : f; }
export function select(f: Vec2b, t: Vec2b, cond: Vec2b): Vec2b {
	return { x: cond.x ? t.x : f.x, y: cond.y ? t.y : f.y };
}
export function select(f: Vec3b, t: Vec3b, cond: boolean): Vec3b { return cond ? t : f; }
export function select(f: Vec3b, t: Vec3b, cond: Vec3b): Vec3b {
	return { x: cond.x ? t.x : f.x, y: cond.y ? t.y : f.y, z: cond.z ? t.z : f.z };
}
export function select(f: Vec4b, t: Vec4b, cond: boolean): Vec4b { return cond ? t : f; }
export function select(f: Vec4b, t: Vec4b, cond: Vec4b): Vec4b {
	return {
		x: cond.x ? t.x : f.x,
		y: cond.y ? t.y : f.y,
		z: cond.z ? t.z : f.z,
		w: cond.w ? t.w : f.w,
	};
}
export function builtin(): void {}
export function location(): void {}
export function binding(): void {}
export function sampleType(): void {}
export function samplerType(): void {}
export function feature(): void {}
export function interpolate(): void {}
export function access(): void {}
export function format(): void {}

export function workgroupBarrier(): void {}
export function storageBarrier(): void {}
export function textureBarrier(): void {}

// WGSL's workgroupUniformLoad(&v): a barrier, a read of workgroup memory that every invocation
// of the group sees alike, and a barrier. The CPU runs one invocation at a time, so it is the read.
export function workgroupUniformLoad(ref v: float32): float32 { return v; }
export function workgroupUniformLoad(ref v: int32): int32 { return v; }
export function workgroupUniformLoad(ref v: uint32): uint32 { return v; }
export function workgroupUniformLoad(ref v: boolean): boolean { return v; }

// WGSL's atomic<i32> and atomic<u32>, in a storage buffer element or workgroup memory. An
// operation takes it by ref, as WGSL takes &a; the CPU runs one invocation at a time, so each
// is a plain read-modify-write that returns the old value.
export struct AtomicI32 {
	value: int32;
}

export struct AtomicU32 {
	value: uint32;
}

export struct AtomicExchangeI32 {
	oldValue: int32;
	exchanged: boolean;
}

export struct AtomicExchangeU32 {
	oldValue: uint32;
	exchanged: boolean;
}

export function atomicLoad(ref a: AtomicI32): int32 { return a.value; }
export function atomicLoad(ref a: AtomicU32): uint32 { return a.value; }
export function atomicStore(ref a: AtomicI32, v: int32): void { a.value = v; }
export function atomicStore(ref a: AtomicU32, v: uint32): void { a.value = v; }

export function atomicAdd(ref a: AtomicI32, v: int32): int32 {
	const old = a.value;
	a.value = old + v;
	return old;
}

export function atomicAdd(ref a: AtomicU32, v: uint32): uint32 {
	const old = a.value;
	a.value = old + v;
	return old;
}

export function atomicSub(ref a: AtomicI32, v: int32): int32 {
	const old = a.value;
	a.value = old - v;
	return old;
}

export function atomicSub(ref a: AtomicU32, v: uint32): uint32 {
	const old = a.value;
	a.value = old - v;
	return old;
}

export function atomicMax(ref a: AtomicI32, v: int32): int32 {
	const old = a.value;
	a.value = v > old ? v : old;
	return old;
}

export function atomicMax(ref a: AtomicU32, v: uint32): uint32 {
	const old = a.value;
	a.value = v > old ? v : old;
	return old;
}

export function atomicMin(ref a: AtomicI32, v: int32): int32 {
	const old = a.value;
	a.value = v < old ? v : old;
	return old;
}

export function atomicMin(ref a: AtomicU32, v: uint32): uint32 {
	const old = a.value;
	a.value = v < old ? v : old;
	return old;
}

export function atomicAnd(ref a: AtomicI32, v: int32): int32 {
	const old = a.value;
	a.value = old & v;
	return old;
}

export function atomicAnd(ref a: AtomicU32, v: uint32): uint32 {
	const old = a.value;
	a.value = old & v;
	return old;
}

export function atomicOr(ref a: AtomicI32, v: int32): int32 {
	const old = a.value;
	a.value = old | v;
	return old;
}

export function atomicOr(ref a: AtomicU32, v: uint32): uint32 {
	const old = a.value;
	a.value = old | v;
	return old;
}

export function atomicXor(ref a: AtomicI32, v: int32): int32 {
	const old = a.value;
	a.value = old ^ v;
	return old;
}

export function atomicXor(ref a: AtomicU32, v: uint32): uint32 {
	const old = a.value;
	a.value = old ^ v;
	return old;
}

export function atomicExchange(ref a: AtomicI32, v: int32): int32 {
	const old = a.value;
	a.value = v;
	return old;
}

export function atomicExchange(ref a: AtomicU32, v: uint32): uint32 {
	const old = a.value;
	a.value = v;
	return old;
}

// A weak exchange may fail on the GPU though the values match; the CPU's never does.
export function atomicCompareExchangeWeak(
	ref a: AtomicI32,
	compare: int32,
	v: int32,
): AtomicExchangeI32 {
	const old = a.value;
	if (old == compare) { a.value = v; }
	return { oldValue: old, exchanged: old == compare };
}

export function atomicCompareExchangeWeak(
	ref a: AtomicU32,
	compare: uint32,
	v: uint32,
): AtomicExchangeU32 {
	const old = a.value;
	if (old == compare) { a.value = v; }
	return { oldValue: old, exchanged: old == compare };
}

export function discard(): never {
	unreachable("discard: a fragment is discarded only on the GPU");
}

export function hook<P>(phase: P): P { return phase; }

export struct Texture2d {
	width: int32;
	height: int32;
	texels: float32[];
}

// The sampler a void3d texture is drawn with (src/gpu/doorGpu.ms doorMakeSampler): one filter for
// magnifying and minifying, one wrap for both axes, no mip levels.
export struct Sampler {
	nearest: boolean;
	wrap: Wrap;
}

// WGSL's texture_storage_2d: a compute entry writes it texel by texel (textureStore). Its texel
// format is the binding's @format, so on the CPU it holds four floats per texel like Texture2d.
export struct StorageTexture2d {
	width: int32;
	height: int32;
	texels: float32[];
}

export function textureDimensions(texture: StorageTexture2d): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(texture: StorageTexture2d, at: Vec2i, value: Vec4f): void {
	const first = texelFirst("textureStore", texture.width, texture.height, 1, at.x, at.y, 0);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2d, at: Vec2i): Vec4f {
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_storage_2d_array: textureStore and textureLoad name the layer as an operand of
// its own, after the texel coordinate. Its texels run layer by layer, four floats a texel.
export struct StorageTexture2dArray {
	width: int32;
	height: int32;
	layers: int32;
	texels: float32[];
}

export function textureDimensions(texture: StorageTexture2dArray): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(
	texture: StorageTexture2dArray,
	at: Vec2i,
	layer: int32,
	value: Vec4f,
): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dArray, at: Vec2i, layer: int32): Vec4f {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_storage_3d: its texels run slice by slice, four floats a texel.
export struct StorageTexture3d {
	width: int32;
	height: int32;
	depth: int32;
	texels: float32[];
}

export function textureDimensions(texture: StorageTexture3d): Vec3i {
	return { x: texture.width, y: texture.height, z: texture.depth };
}

export function textureStore(texture: StorageTexture3d, at: Vec3i, value: Vec4f): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture3d, at: Vec3i): Vec4f {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_storage_1d: one row of texels addressed by a scalar, four floats a texel.
export struct StorageTexture1d {
	width: int32;
	texels: float32[];
}

export function textureDimensions(texture: StorageTexture1d): int32 {
	return texture.width;
}

export function textureStore(texture: StorageTexture1d, at: int32, value: Vec4f): void {
	const first = texelFirst("textureStore", texture.width, 1, 1, at, 0, 0);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture1d, at: int32): Vec4f {
	const first = texelFirst("textureLoad", texture.width, 1, 1, at, 0, 0);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_storage_2d of a uint format (r32uint, rgba16uint, ...): its texel is a
// vec4<u32>, so the texels are four uint32 each and textureLoad and textureStore take a Vec4u.
export struct StorageTexture2dU32 {
	width: int32;
	height: int32;
	texels: uint32[];
}

export function textureDimensions(texture: StorageTexture2dU32): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(texture: StorageTexture2dU32, at: Vec2i, value: Vec4u): void {
	const first = texelFirst("textureStore", texture.width, texture.height, 1, at.x, at.y, 0);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dU32, at: Vec2i): Vec4u {
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

export struct StorageTexture2dArrayU32 {
	width: int32;
	height: int32;
	layers: int32;
	texels: uint32[];
}

export function textureDimensions(texture: StorageTexture2dArrayU32): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(
	texture: StorageTexture2dArrayU32,
	at: Vec2i,
	layer: int32,
	value: Vec4u,
): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dArrayU32, at: Vec2i, layer: int32): Vec4u {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

export struct StorageTexture3dU32 {
	width: int32;
	height: int32;
	depth: int32;
	texels: uint32[];
}

export function textureDimensions(texture: StorageTexture3dU32): Vec3i {
	return { x: texture.width, y: texture.height, z: texture.depth };
}

export function textureStore(texture: StorageTexture3dU32, at: Vec3i, value: Vec4u): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture3dU32, at: Vec3i): Vec4u {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_storage_2d of a sint format (r32sint, rgba16sint, ...): its texel is a
// vec4<i32>, so the texels are four int32 each and textureLoad and textureStore take a Vec4i.
export struct StorageTexture2dI32 {
	width: int32;
	height: int32;
	texels: int32[];
}

export function textureDimensions(texture: StorageTexture2dI32): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(texture: StorageTexture2dI32, at: Vec2i, value: Vec4i): void {
	const first = texelFirst("textureStore", texture.width, texture.height, 1, at.x, at.y, 0);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dI32, at: Vec2i): Vec4i {
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

export struct StorageTexture2dArrayI32 {
	width: int32;
	height: int32;
	layers: int32;
	texels: int32[];
}

export function textureDimensions(texture: StorageTexture2dArrayI32): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(
	texture: StorageTexture2dArrayI32,
	at: Vec2i,
	layer: int32,
	value: Vec4i,
): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dArrayI32, at: Vec2i, layer: int32): Vec4i {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

export struct StorageTexture3dI32 {
	width: int32;
	height: int32;
	depth: int32;
	texels: int32[];
}

export function textureDimensions(texture: StorageTexture3dI32): Vec3i {
	return { x: texture.width, y: texture.height, z: texture.depth };
}

export function textureStore(texture: StorageTexture3dI32, at: Vec3i, value: Vec4i): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture3dI32, at: Vec3i): Vec4i {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

function insideTexture(width: int32, height: int32, at: Vec2i): boolean {
	return at.x >= 0 && at.y >= 0 && at.x < width && at.y < height;
}

function storeTexel(texels: float32[], first: int32, value: Vec4f): void {
	texels[first] = value.x;
	texels[first + 1] = value.y;
	texels[first + 2] = value.z;
	texels[first + 3] = value.w;
}

function loadTexel(texels: float32[], first: int32): Vec4f {
	return { x: texels[first], y: texels[first + 1], z: texels[first + 2], w: texels[first + 3] };
}

function storeTexel(texels: uint32[], first: int32, value: Vec4u): void {
	texels[first] = value.x;
	texels[first + 1] = value.y;
	texels[first + 2] = value.z;
	texels[first + 3] = value.w;
}

function loadTexel(texels: uint32[], first: int32): Vec4u {
	return { x: texels[first], y: texels[first + 1], z: texels[first + 2], w: texels[first + 3] };
}

function storeTexel(texels: int32[], first: int32, value: Vec4i): void {
	texels[first] = value.x;
	texels[first + 1] = value.y;
	texels[first + 2] = value.z;
	texels[first + 3] = value.w;
}

function loadTexel(texels: int32[], first: int32): Vec4i {
	return { x: texels[first], y: texels[first + 1], z: texels[first + 2], w: texels[first + 3] };
}

// The size is signed, as the texel coordinate it bounds is (docs/VOCABULARY.md, "A name brings
// its meaning").
export function textureDimensions(texture: Texture2d, level: int32): Vec2i {
	if (level != 0) { unreachable("textureDimensions: the CPU texture has no mip levels"); }
	return { x: texture.width, y: texture.height };
}

export function textureLoad(texture: Texture2d, at: Vec2i, level: int32): Vec4f {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	if (!insideTexture(texture.width, texture.height, at)) {
		unreachable("textureLoad: the texel is outside the texture");
	}
	return texelAt(texture, at.x, at.y);
}

// WGSL's texture_2d<u32>: four uint32 a texel, fetched, never filtered.
export struct Texture2dU32 {
	width: int32;
	height: int32;
	texels: uint32[];
}

export function textureLoad(texture: Texture2dU32, at: Vec2i, level: int32): Vec4u {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_2d_array<u32>: layers of one size, four uint32s a texel, fetched, never filtered.
export struct Texture2dArrayU32 {
	width: int32;
	height: int32;
	layers: int32;
	texels: uint32[];
}

export function textureLoad(
	texture: Texture2dArrayU32,
	at: Vec2i,
	layer: int32,
	level: int32,
): Vec4u {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	checkedLayer("textureLoad", layer, texture.layers);
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_3d<u32>: slices of one size, four uint32s a texel, fetched, never filtered.
export struct Texture3dU32 {
	width: int32;
	height: int32;
	depth: int32;
	texels: uint32[];
}

export function textureLoad(texture: Texture3dU32, at: Vec3i, level: int32): Vec4u {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_2d_array<f32>: layers of one size, one picked by its index.
export struct Texture2dArray {
	width: int32;
	height: int32;
	layers: int32;
	texels: float32[];
}

function layerOf(op: string, texture: Texture2dArray, layer: int32): Texture2d {
	checkedLayer(op, layer, texture.layers);
	const size = texture.width * texture.height * 4;
	return {
		width: texture.width,
		height: texture.height,
		texels: sliceTexels(texture.texels, layer * size, size),
	};
}

export function textureLoad(
	texture: Texture2dArray,
	at: Vec2i,
	layer: int32,
	level: int32,
): Vec4f {
	return textureLoad(layerOf("textureLoad", texture, layer), at, level);
}

export function textureSample(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
): Vec4f {
	return textureSample(layerOf("textureSample", texture, layer), sampler, uv);
}

// WGSL's textureSampleLevel, textureSampleBias and textureSampleGrad choose the mip level: given,
// biased, or from given derivatives. The Vulkan specification's "Level-of-Detail Operation" clamps
// that level to the image's levels, and a CPU texture has one, so each samples as textureSample.
export function textureSampleLevel(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	level: float32,
): Vec4f {
	return textureSample(texture, sampler, uv);
}

export function textureSampleBias(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	bias: float32,
): Vec4f {
	return textureSample(texture, sampler, uv);
}

export function textureSampleGrad(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	ddx: Vec2f,
	ddy: Vec2f,
): Vec4f {
	return textureSample(texture, sampler, uv);
}

export function textureSampleLevel(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	level: float32,
): Vec4f {
	return textureSample(layerOf("textureSampleLevel", texture, layer), sampler, uv);
}

export function textureSampleBias(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	bias: float32,
): Vec4f {
	return textureSample(layerOf("textureSampleBias", texture, layer), sampler, uv);
}

export function textureSampleGrad(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	ddx: Vec2f,
	ddy: Vec2f,
): Vec4f {
	return textureSample(layerOf("textureSampleGrad", texture, layer), sampler, uv);
}

// WGSL's texture_cube<f32>: six square faces in the order +X, -X, +Y, -Y, +Z, -Z.
export struct TextureCube {
	size: int32;
	texels: float32[];
}

// The face a direction reads and where on it, by the OpenGL specification's cube map table
// ("Cube Map Texture Selection"): the major axis picks the face, a tie going to x, then y.
function cubeFaceIndex(dir: Vec3f): int32 {
	const ax = abs(dir.x);
	const ay = abs(dir.y);
	const az = abs(dir.z);
	return ax >= ay && ax >= az ? (dir.x >= 0.0 ? 0 : 1) :
		ay >= az ? (dir.y >= 0.0 ? 2 : 3) : (dir.z >= 0.0 ? 4 : 5);
}

function cubeFaceOf(texture: TextureCube, dir: Vec3f): Texture2d {
	const face = cubeFaceIndex(dir);
	const size = texture.size * texture.size * 4;
	return {
		width: texture.size,
		height: texture.size,
		texels: sliceTexels(texture.texels, face * size, size),
	};
}

function cubeFaceUv(dir: Vec3f): Vec2f {
	const ax = abs(dir.x);
	const ay = abs(dir.y);
	const az = abs(dir.z);
	let sc: float32 = 0.0;
	let tc: float32 = 0.0;
	let ma: float32 = 0.0;
	if (ax >= ay && ax >= az) {
		sc = dir.x >= 0.0 ? -dir.z : dir.z;
		tc = -dir.y;
		ma = ax;
	} else if (ay >= az) {
		sc = dir.x;
		tc = dir.y >= 0.0 ? dir.z : -dir.z;
		ma = ay;
	} else {
		sc = dir.z >= 0.0 ? dir.x : -dir.x;
		tc = -dir.y;
		ma = az;
	}
	if (!(ma > 0.0)) { unreachable("textureSample: a cube is sampled along a zero direction"); }
	return { x: (sc / ma + 1.0) * 0.5, y: (tc / ma + 1.0) * 0.5 };
}

export function textureSample(texture: TextureCube, sampler: Sampler, dir: Vec3f): Vec4f {
	const clamped: Sampler = { nearest: sampler.nearest, wrap: Wrap.Clamp };
	return textureSample(cubeFaceOf(texture, dir), clamped, cubeFaceUv(dir));
}

export function textureSampleLevel(
	texture: TextureCube,
	sampler: Sampler,
	dir: Vec3f,
	level: float32,
): Vec4f {
	return textureSample(texture, sampler, dir);
}

function texelAt(texture: Texture2d, x: int32, y: int32): Vec4f {
	return loadTexel(texture.texels, (y * texture.width + x) * 4);
}

function lerp(a: Vec4f, b: Vec4f, t: float32): Vec4f {
	return {
		x: a.x + (b.x - a.x) * t,
		y: a.y + (b.y - a.y) * t,
		z: a.z + (b.z - a.z) * t,
		w: a.w + (b.w - a.w) * t,
	};
}

// WGSL's texture offset is a constant in [-8, 7] added to the texel indices before they wrap
// (the Vulkan specification's "Texel Offset" and "Wrapping Operation").
function checkedOffset(offset: Vec2i): Vec2i {
	if (offset.x < -8 || offset.x > 7 || offset.y < -8 || offset.y > 7) {
		unreachable("a texture offset is a constant in [-8, 7]");
	}
	return offset;
}

function sampleAt(texture: Texture2d, sampler: Sampler, uv: Vec2f, offset: Vec2i): Vec4f {
	const width = texture.width;
	const height = texture.height;
	const wrap = sampler.wrap;
	if (sampler.nearest) {
		const x = wrapped(texelIndex(uv.x * (width as float32)) + offset.x, width, wrap);
		return texelAt(texture, x,
			wrapped(texelIndex(uv.y * (height as float32)) + offset.y, height, wrap));
	}
	const u: float32 = uv.x * (width as float32) - 0.5;
	const v: float32 = uv.y * (height as float32) - 0.5;
	const column = texelIndex(u);
	const row = texelIndex(v);
	const x0 = wrapped(column + offset.x, width, wrap);
	const x1 = wrapped(column + 1 + offset.x, width, wrap);
	const y0 = wrapped(row + offset.y, height, wrap);
	const y1 = wrapped(row + 1 + offset.y, height, wrap);
	const fractionU: float32 = u - (column as float32);
	const fractionV: float32 = v - (row as float32);
	const top = lerp(texelAt(texture, x0, y0), texelAt(texture, x1, y0), fractionU);
	const bottom = lerp(texelAt(texture, x0, y1), texelAt(texture, x1, y1), fractionU);
	return lerp(top, bottom, fractionV);
}

// WGSL's textureSample on a texture of one mip level, as void3d's are.
export function textureSample(texture: Texture2d, sampler: Sampler, uv: Vec2f): Vec4f {
	return sampleAt(texture, sampler, uv, { x: 0, y: 0 });
}

export function textureSample(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	offset: Vec2i,
): Vec4f {
	return sampleAt(texture, sampler, uv, checkedOffset(offset));
}

// WGSL's texture_2d<i32>: four int32 a texel, fetched, never filtered.
export struct Texture2dI32 {
	width: int32;
	height: int32;
	texels: int32[];
}

export function textureLoad(texture: Texture2dI32, at: Vec2i, level: int32): Vec4i {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_2d_array<i32>: layers of one size, four int32s a texel, fetched, never filtered.
export struct Texture2dArrayI32 {
	width: int32;
	height: int32;
	layers: int32;
	texels: int32[];
}

export function textureLoad(
	texture: Texture2dArrayI32,
	at: Vec2i,
	layer: int32,
	level: int32,
): Vec4i {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	checkedLayer("textureLoad", layer, texture.layers);
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_3d<i32>: slices of one size, four int32s a texel, fetched, never filtered.
export struct Texture3dI32 {
	width: int32;
	height: int32;
	depth: int32;
	texels: int32[];
}

export function textureLoad(texture: Texture3dI32, at: Vec3i, level: int32): Vec4i {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_multisampled_2d<f32>: `samples` images of one size, four floats a texel, the
// sample of a texel at `((sample * height + y) * width + x) * 4`. It is fetched, never filtered.
export struct TextureMultisampled2d {
	width: int32;
	height: int32;
	samples: int32;
	texels: float32[];
}

export function textureDimensions(texture: TextureMultisampled2d): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureNumSamples(texture: TextureMultisampled2d): int32 {
	return texture.samples;
}

export function textureLoad(
	texture: TextureMultisampled2d,
	at: Vec2i,
	sampleIndex: int32,
): Vec4f {
	if (sampleIndex < 0 || sampleIndex >= texture.samples) {
		unreachable("textureLoad: the sample is outside the texture");
	}
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.samples, at.x, at.y, sampleIndex);
	return loadTexel(texture.texels, first);
}

// WGSL's texture_1d<f32>: one row of texels addressed by a scalar, four floats a texel. WGSL gives
// it textureSample and textureSampleLevel only, never a bias, derivatives or an offset, and it has
// one mip level, so a sample is the 2D sample of a one-texel-high texture at the middle of its row.
export struct Texture1d {
	width: int32;
	texels: float32[];
}

function rowOf(texture: Texture1d): Texture2d {
	return { width: texture.width, height: 1, texels: texture.texels };
}

export function textureDimensions(texture: Texture1d, level: int32): int32 {
	if (level != 0) { unreachable("textureDimensions: the CPU texture has no mip levels"); }
	return texture.width;
}

export function textureLoad(texture: Texture1d, at: int32, level: int32): Vec4f {
	return textureLoad(rowOf(texture), { x: at, y: 0 }, level);
}

export function textureSample(texture: Texture1d, sampler: Sampler, u: float32): Vec4f {
	return textureSample(rowOf(texture), sampler, { x: u, y: 0.5 });
}

export function textureSampleLevel(
	texture: Texture1d,
	sampler: Sampler,
	u: float32,
	level: float32,
): Vec4f {
	return textureSample(texture, sampler, u);
}

// WGSL's texture_3d<f32>: slices of one size, four floats a texel.
export struct Texture3d {
	width: int32;
	height: int32;
	depth: int32;
	texels: float32[];
}

function sliceOf(texture: Texture3d, z: int32): Texture2d {
	const size = texture.width * texture.height * 4;
	return {
		width: texture.width,
		height: texture.height,
		texels: sliceTexels(texture.texels, z * size, size),
	};
}

export function textureDimensions(texture: Texture3d, level: int32): Vec3i {
	if (level != 0) { unreachable("textureDimensions: the CPU texture has no mip levels"); }
	return { x: texture.width, y: texture.height, z: texture.depth };
}

export function textureLoad(texture: Texture3d, at: Vec3i, level: int32): Vec4f {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	if (at.z < 0 || at.z >= texture.depth ||
		!insideTexture(texture.width, texture.height, { x: at.x, y: at.y })) {
		unreachable("textureLoad: the texel is outside the texture");
	}
	return texelAt(sliceOf(texture, at.z), at.x, at.y);
}

// Trilinear on a texture of one level: each of the two slices around the coordinate is sampled
// as textureSample, then the results mix by the coordinate's fraction between them.
function sample3d(texture: Texture3d, sampler: Sampler, uv: Vec3f, offset: Vec3i): Vec4f {
	const depth = texture.depth;
	const flat: Vec2f = { x: uv.x, y: uv.y };
	const plane: Vec2i = checkedOffset({ x: offset.x, y: offset.y });
	if (offset.z < -8 || offset.z > 7) { unreachable("a texture offset is a constant in [-8, 7]"); }
	if (sampler.nearest) {
		const z = wrapped(texelIndex(uv.z * (depth as float32)) + offset.z, depth, sampler.wrap);
		return sampleAt(sliceOf(texture, z), sampler, flat, plane);
	}
	const w: float32 = uv.z * (depth as float32) - 0.5;
	const slice = texelIndex(w);
	const z0 = wrapped(slice + offset.z, depth, sampler.wrap);
	const z1 = wrapped(slice + 1 + offset.z, depth, sampler.wrap);
	return lerp(sampleAt(sliceOf(texture, z0), sampler, flat, plane),
		sampleAt(sliceOf(texture, z1), sampler, flat, plane), w - (slice as float32));
}

export function textureSample(texture: Texture3d, sampler: Sampler, uv: Vec3f): Vec4f {
	return sample3d(texture, sampler, uv, { x: 0, y: 0, z: 0 });
}

export function textureSample(
	texture: Texture3d,
	sampler: Sampler,
	uv: Vec3f,
	offset: Vec3i,
): Vec4f {
	return sample3d(texture, sampler, uv, offset);
}

export function textureSampleLevel(
	texture: Texture3d,
	sampler: Sampler,
	uv: Vec3f,
	level: float32,
): Vec4f {
	return textureSample(texture, sampler, uv);
}

// WGSL's sampler_comparison: Sampler's filter and wrap, and the function a depth texel is
// compared with, as the Vulkan specification's "Depth Compare Operation" (reference OP texel).
export struct SamplerComparison {
	nearest: boolean;
	wrap: Wrap;
	compare: Compare;
}

// WGSL's texture_depth_2d, texture_depth_2d_array and texture_depth_cube: one float32 a texel.
export struct TextureDepth2d {
	width: int32;
	height: int32;
	texels: float32[];
}

export struct TextureDepth2dArray {
	width: int32;
	height: int32;
	layers: int32;
	texels: float32[];
}

export struct TextureDepthCube {
	size: int32;
	texels: float32[];
}

// The comparison runs per texel before the filter mixes the results (PCF), so the compared
// texels become a color texture whose x is the result, and textureSample does the rest.
function comparedTexels(
	sampler: SamplerComparison,
	reference: float32,
	texels: float32[],
	first: int32,
	size: Vec2i,
): Texture2d {
	let compared: float32[] = [];
	for (let i = 0; i < size.x * size.y; i++) {
		compared.push(depthPasses(sampler.compare, reference, texels[first + i]));
		compared.push(0.0);
		compared.push(0.0);
		compared.push(0.0);
	}
	return { width: size.x, height: size.y, texels: compared };
}

function plainSampler(sampler: SamplerComparison): Sampler {
	return { nearest: sampler.nearest, wrap: sampler.wrap };
}

export function textureSampleCompare(
	texture: TextureDepth2d,
	sampler: SamplerComparison,
	uv: Vec2f,
	reference: float32,
): float32 {
	const size: Vec2i = { x: texture.width, y: texture.height };
	const compared = comparedTexels(sampler, reference, texture.texels, 0, size);
	return textureSample(compared, plainSampler(sampler), uv).x;
}

export function textureSampleCompare(
	texture: TextureDepth2dArray,
	sampler: SamplerComparison,
	uv: Vec2f,
	layer: int32,
	reference: float32,
): float32 {
	checkedLayer("textureSampleCompare", layer, texture.layers);
	const size: Vec2i = { x: texture.width, y: texture.height };
	const compared = comparedTexels(sampler, reference, texture.texels,
		layer * texture.width * texture.height, size);
	return textureSample(compared, plainSampler(sampler), uv).x;
}

export function textureSampleCompare(
	texture: TextureDepthCube,
	sampler: SamplerComparison,
	dir: Vec3f,
	reference: float32,
): float32 {
	const size: Vec2i = { x: texture.size, y: texture.size };
	const compared = comparedTexels(sampler, reference, texture.texels,
		cubeFaceIndex(dir) * texture.size * texture.size, size);
	const clamped: Sampler = { nearest: sampler.nearest, wrap: Wrap.Clamp };
	return textureSample(compared, clamped, cubeFaceUv(dir)).x;
}

// A CPU depth texture has one level, so the level form compares as textureSampleCompare does.
export function textureSampleCompareLevel(
	texture: TextureDepth2d,
	sampler: SamplerComparison,
	uv: Vec2f,
	reference: float32,
): float32 {
	return textureSampleCompare(texture, sampler, uv, reference);
}

export function textureSampleCompareLevel(
	texture: TextureDepth2dArray,
	sampler: SamplerComparison,
	uv: Vec2f,
	layer: int32,
	reference: float32,
): float32 {
	return textureSampleCompare(texture, sampler, uv, layer, reference);
}

export function textureSampleCompareLevel(
	texture: TextureDepthCube,
	sampler: SamplerComparison,
	dir: Vec3f,
	reference: float32,
): float32 {
	return textureSampleCompare(texture, sampler, dir, reference);
}

// WGSL's textureSampleLevel on a depth texture takes an integer level and answers the depth
// itself, no comparison. A CPU depth texture has one level and a level past the last clamps to
// it (the Vulkan specification's "Level-of-Detail Operation"), so each samples the texels as
// textureSample does, read as the x of a color texture.
function depthColor(texels: float32[], first: int32, size: Vec2i): Texture2d {
	let colors: float32[] = [];
	for (let i = 0; i < size.x * size.y; i++) {
		colors.push(texels[first + i]);
		colors.push(0.0);
		colors.push(0.0);
		colors.push(0.0);
	}
	return { width: size.x, height: size.y, texels: colors };
}

export function textureSampleLevel(
	texture: TextureDepth2d,
	sampler: Sampler,
	uv: Vec2f,
	level: int32,
): float32 {
	const size: Vec2i = { x: texture.width, y: texture.height };
	return textureSample(depthColor(texture.texels, 0, size), sampler, uv).x;
}

export function textureSampleLevel(
	texture: TextureDepth2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	level: int32,
): float32 {
	checkedLayer("textureSampleLevel", layer, texture.layers);
	const size: Vec2i = { x: texture.width, y: texture.height };
	const colors = depthColor(texture.texels, layer * texture.width * texture.height, size);
	return textureSample(colors, sampler, uv).x;
}

export function textureSampleLevel(
	texture: TextureDepthCube,
	sampler: Sampler,
	dir: Vec3f,
	level: int32,
): float32 {
	const size: Vec2i = { x: texture.size, y: texture.size };
	const colors = depthColor(
		texture.texels, cubeFaceIndex(dir) * texture.size * texture.size, size);
	const clamped: Sampler = { nearest: sampler.nearest, wrap: Wrap.Clamp };
	return textureSample(colors, clamped, cubeFaceUv(dir)).x;
}

// WGSL's constant texel offset on every sampling builtin that takes one: the last argument,
// a vec2<i32> (vec3<i32> for a 3d texture) in [-8, 7], shifts the texels read, not the
// coordinate, so the filter and the wrap act on the shifted indices. A cube has no offset.
export function textureSample(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(layerOf("textureSample", texture, layer), sampler, uv, checkedOffset(offset));
}

export function textureSampleLevel(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	level: float32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(texture, sampler, uv, checkedOffset(offset));
}

export function textureSampleLevel(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	level: float32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(layerOf("textureSampleLevel", texture, layer), sampler, uv,
		checkedOffset(offset));
}

export function textureSampleLevel(
	texture: Texture3d,
	sampler: Sampler,
	uv: Vec3f,
	level: float32,
	offset: Vec3i,
): Vec4f {
	return sample3d(texture, sampler, uv, offset);
}

export function textureSampleBias(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	bias: float32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(texture, sampler, uv, checkedOffset(offset));
}

export function textureSampleBias(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	bias: float32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(layerOf("textureSampleBias", texture, layer), sampler, uv,
		checkedOffset(offset));
}

export function textureSampleGrad(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	ddx: Vec2f,
	ddy: Vec2f,
	offset: Vec2i,
): Vec4f {
	return sampleAt(texture, sampler, uv, checkedOffset(offset));
}

export function textureSampleGrad(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	ddx: Vec2f,
	ddy: Vec2f,
	offset: Vec2i,
): Vec4f {
	return sampleAt(layerOf("textureSampleGrad", texture, layer), sampler, uv,
		checkedOffset(offset));
}

export function textureSampleLevel(
	texture: TextureDepth2d,
	sampler: Sampler,
	uv: Vec2f,
	level: int32,
	offset: Vec2i,
): float32 {
	const size: Vec2i = { x: texture.width, y: texture.height };
	return sampleAt(depthColor(texture.texels, 0, size), sampler, uv, checkedOffset(offset)).x;
}

export function textureSampleLevel(
	texture: TextureDepth2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	level: int32,
	offset: Vec2i,
): float32 {
	checkedLayer("textureSampleLevel", layer, texture.layers);
	const size: Vec2i = { x: texture.width, y: texture.height };
	const colors = depthColor(texture.texels, layer * texture.width * texture.height, size);
	return sampleAt(colors, sampler, uv, checkedOffset(offset)).x;
}

export function textureSampleCompare(
	texture: TextureDepth2d,
	sampler: SamplerComparison,
	uv: Vec2f,
	reference: float32,
	offset: Vec2i,
): float32 {
	const size: Vec2i = { x: texture.width, y: texture.height };
	const compared = comparedTexels(sampler, reference, texture.texels, 0, size);
	return sampleAt(compared, plainSampler(sampler), uv, checkedOffset(offset)).x;
}

export function textureSampleCompare(
	texture: TextureDepth2dArray,
	sampler: SamplerComparison,
	uv: Vec2f,
	layer: int32,
	reference: float32,
	offset: Vec2i,
): float32 {
	checkedLayer("textureSampleCompare", layer, texture.layers);
	const size: Vec2i = { x: texture.width, y: texture.height };
	const compared = comparedTexels(sampler, reference, texture.texels,
		layer * texture.width * texture.height, size);
	return sampleAt(compared, plainSampler(sampler), uv, checkedOffset(offset)).x;
}

export function textureSampleCompareLevel(
	texture: TextureDepth2d,
	sampler: SamplerComparison,
	uv: Vec2f,
	reference: float32,
	offset: Vec2i,
): float32 {
	return textureSampleCompare(texture, sampler, uv, reference, offset);
}

export function textureSampleCompareLevel(
	texture: TextureDepth2dArray,
	sampler: SamplerComparison,
	uv: Vec2f,
	layer: int32,
	reference: float32,
	offset: Vec2i,
): float32 {
	return textureSampleCompare(texture, sampler, uv, layer, reference, offset);
}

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
