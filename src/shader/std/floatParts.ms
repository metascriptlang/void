import { binaryExponent, finite } from "./bits";
import { Vec2f, Vec3f, Vec4f } from "./floatVectors";
import { Vec2i, Vec3i, Vec4i, vec2f, vec2i, vec3f, vec3i, vec4f, vec4i } from "./vectors";

// WGSL's ldexp: e1 * 2^e2. The specification leaves an e2 past 128 undefined.
export function ldexp(x: float32, e: int32): float32 {
	if (e > 128) { unreachable("ldexp: the exponent is past 128, which WGSL leaves undefined"); }
	return (x * Math.pow(2.0, e as float64)) as float32;
}
export function ldexp(x: Vec2f, e: Vec2i): Vec2f { return vec2f(ldexp(x.x, e.x), ldexp(x.y, e.y)); }
export function ldexp(x: Vec3f, e: Vec3i): Vec3f {
	return vec3f(ldexp(x.x, e.x), ldexp(x.y, e.y), ldexp(x.z, e.z));
}
export function ldexp(x: Vec4f, e: Vec4i): Vec4f {
	return vec4f(ldexp(x.x, e.x), ldexp(x.y, e.y), ldexp(x.z, e.z), ldexp(x.w, e.w));
}

// WGSL's modf and frexp answer a struct whose fields the specification names: a fraction and the
// whole part or the exponent. Each width of each is a ./std struct, as the atomic exchange results
// are; the IR marks the type as one a printer declares. An infinity or NaN has no result the
// targets agree on, so the oracle refuses it.
export struct ModfResultF32 {
	fract: float32;
	whole: float32;
}

export struct ModfResultVec2f {
	fract: Vec2f;
	whole: Vec2f;
}

export struct ModfResultVec3f {
	fract: Vec3f;
	whole: Vec3f;
}

export struct ModfResultVec4f {
	fract: Vec4f;
	whole: Vec4f;
}

export struct FrexpResultF32 {
	fract: float32;
	exp: int32;
}

export struct FrexpResultVec2f {
	fract: Vec2f;
	exp: Vec2i;
}

export struct FrexpResultVec3f {
	fract: Vec3f;
	exp: Vec3i;
}

export struct FrexpResultVec4f {
	fract: Vec4f;
	exp: Vec4i;
}

export function modf(x: float32): ModfResultF32 {
	const whole = Math.trunc(finite(x)) as float32;
	return { fract: x - whole, whole };
}
export function modf(v: Vec2f): ModfResultVec2f {
	const x = modf(v.x);
	const y = modf(v.y);
	return { fract: vec2f(x.fract, y.fract), whole: vec2f(x.whole, y.whole) };
}
export function modf(v: Vec3f): ModfResultVec3f {
	const x = modf(v.x);
	const y = modf(v.y);
	const z = modf(v.z);
	return { fract: vec3f(x.fract, y.fract, z.fract), whole: vec3f(x.whole, y.whole, z.whole) };
}
export function modf(v: Vec4f): ModfResultVec4f {
	const x = modf(v.x);
	const y = modf(v.y);
	const z = modf(v.z);
	const w = modf(v.w);
	return {
		fract: vec4f(x.fract, y.fract, z.fract, w.fract),
		whole: vec4f(x.whole, y.whole, z.whole, w.whole),
	};
}

// C's frexp: x = fract * 2^exp with |fract| in [0.5, 1), and a zero keeps its sign and exponent 0.
export function frexp(x: float32): FrexpResultF32 {
	if (finite(x) == 0.0) { return { fract: x, exp: 0 }; }
	const e = binaryExponent(Math.abs(x) as float64) + 1.0;
	return { fract: ((x as float64) / Math.pow(2.0, e)) as float32, exp: e as int32 };
}
export function frexp(v: Vec2f): FrexpResultVec2f {
	const x = frexp(v.x);
	const y = frexp(v.y);
	return { fract: vec2f(x.fract, y.fract), exp: vec2i(x.exp, y.exp) };
}
export function frexp(v: Vec3f): FrexpResultVec3f {
	const x = frexp(v.x);
	const y = frexp(v.y);
	const z = frexp(v.z);
	return { fract: vec3f(x.fract, y.fract, z.fract), exp: vec3i(x.exp, y.exp, z.exp) };
}
export function frexp(v: Vec4f): FrexpResultVec4f {
	const x = frexp(v.x);
	const y = frexp(v.y);
	const z = frexp(v.z);
	const w = frexp(v.w);
	return {
		fract: vec4f(x.fract, y.fract, z.fract, w.fract),
		exp: vec4i(x.exp, y.exp, z.exp, w.exp),
	};
}
