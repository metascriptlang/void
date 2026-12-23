import {
	Access,
	Interpolation,
	Intrinsic,
	Sampling,
	ScalarKind,
	ShaderType,
	ShaderTypeKind,
	TexelFormat,
} from "../ir";
import { isNarrowBits, mathName, unspelled } from "./intrinsic";

export function glslAtomicName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.AtomicLoad | Intrinsic.AtomicAdd | Intrinsic.AtomicSub => "atomicAdd",
		Intrinsic.AtomicMax => "atomicMax",
		Intrinsic.AtomicMin => "atomicMin",
		Intrinsic.AtomicAnd => "atomicAnd",
		Intrinsic.AtomicOr => "atomicOr",
		Intrinsic.AtomicXor => "atomicXor",
		Intrinsic.AtomicCompareExchangeWeak => "atomicCompSwap",
		Intrinsic.AtomicStore | Intrinsic.AtomicExchange => "atomicExchange",
		_ => { unspelled("GLSL atomic", op); },
	};
}

export function exchangeSlot(scalar: ScalarKind): int32 { return scalar == ScalarKind.I32 ? 0 : 1; }

function unsignedOf(signedType: string): string {
	return signedType == "int" ? "uint" : "u" + signedType.substring(1);
}

// The GLSL spelling of the bit and pack builtins. bitCount, findMSB
// and findLSB return int, so an unsigned operand's result is converted back; bitfieldExtract and
// bitfieldInsert are undefined past the 32 bits WGSL clamps to, so the offset and count clamp
// first.
// The offset of an extract and of an insert is printed twice.
export function glslBits(
	op: Intrinsic,
	args: string[],
	resultType: string,
	unsigned: boolean,
): string {
	const call = mathName(op) + "(" + args.join(", ") + ")";
	if (isNarrowBits(op)) { return unsigned ? resultType + "(" + call + ")" : call; }
	if (op == Intrinsic.CountLeadingZeros) {
		return unsigned ? resultType + "(31 - findMSB(" + args[0] + "))" :
			"31 - findMSB(" + unsignedOf(resultType) + "(" + args[0] + "))";
	}
	if (op == Intrinsic.CountTrailingZeros) {
		const word = unsigned ? resultType : unsignedOf(resultType);
		const lowest = word + "(findLSB(" + args[0] + "))";
		return unsigned ? "min(" + lowest + ", 32u)" :
			resultType + "(min(" + lowest + ", 32u))";
	}
	if (op == Intrinsic.ExtractBits) {
		return "bitfieldExtract(" + args[0] + ", int(min(" + args[1] + ", 32u)), int(min(" +
			args[2] + ", 32u - min(" + args[1] + ", 32u))))";
	}
	if (op == Intrinsic.InsertBits) {
		return "bitfieldInsert(" + args[0] + ", " + args[1] + ", int(min(" + args[2] +
			", 32u)), int(min(" + args[3] + ", 32u - min(" + args[2] + ", 32u))))";
	}
	return call;
}

// GLSL's bitcast: the float functions reinterpret, and an i32 and a u32 share their bits through
// the constructor, as WGSL's conversion between them does.
export function glslBitcast(
	from: ScalarKind,
	to: ScalarKind,
	resultType: string,
	arg: string,
): string {
	if (from == ScalarKind.F32) {
		return (to == ScalarKind.I32 ? "floatBitsToInt(" : "floatBitsToUint(") + arg + ")";
	}
	if (to == ScalarKind.F32) {
		return (from == ScalarKind.I32 ? "intBitsToFloat(" : "uintBitsToFloat(") + arg + ")";
	}
	return resultType + "(" + arg + ")";
}

// GLSL's float or vec and the type of the second field: the same for modf, an int or ivec for
// frexp.
export function glslSplitTypes(t: ShaderType): string[] {
	const arg = t.rows == 1 ? "float" : "vec" + String(t.rows);
	if (t.kind == ShaderTypeKind.ModfResult) { return [arg, arg]; }
	return [arg, t.rows == 1 ? "int" : "ivec" + String(t.rows)];
}

// The layout qualifier of a storage texture's format; bgra8unorm has none, so a printer refuses it
// first.
export function glslImageFormat(f: TexelFormat): string {
	return match (f) {
		TexelFormat.Rgba8unorm => "rgba8",
		TexelFormat.Rgba8snorm => "rgba8_snorm",
		TexelFormat.Rgba8uint => "rgba8ui",
		TexelFormat.Rgba8sint => "rgba8i",
		TexelFormat.Rgba16uint => "rgba16ui",
		TexelFormat.Rgba16sint => "rgba16i",
		TexelFormat.Rgba16float => "rgba16f",
		TexelFormat.Rgba32uint => "rgba32ui",
		TexelFormat.Rgba32sint => "rgba32i",
		TexelFormat.Rgba32float => "rgba32f",
		TexelFormat.R32float => "r32f",
		TexelFormat.R32uint => "r32ui",
		TexelFormat.R32sint => "r32i",
		TexelFormat.Rg32float => "rg32f",
		TexelFormat.Rg32uint => "rg32ui",
		TexelFormat.Rg32sint => "rg32i",
		TexelFormat.Bgra8unorm => {
			throw new Error("internal: bgra8unorm has no GLSL image format");
		},
	};
}

export function glslInterpolation(i: Interpolation): string {
	return match (i) {
		Interpolation.Perspective => "",
		Interpolation.Linear => "noperspective ",
		Interpolation.Flat => "flat ",
	};
}

export function glslSampling(s: Sampling): string {
	return match (s) {
		Sampling.Center => "",
		Sampling.Centroid => "centroid ",
		Sampling.Sample => "sample ",
	};
}

// The GLSL function of an intrinsic whose name WGSL spells differently, shared by 430, ES 300 and
// 450.
export function glslMathName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.Round => "roundEven",
		Intrinsic.Atan2 => "atan",
		Intrinsic.LessThan => "lessThan",
		Intrinsic.LessThanEqual => "lessThanEqual",
		Intrinsic.GreaterThan => "greaterThan",
		Intrinsic.GreaterThanEqual => "greaterThanEqual",
		Intrinsic.Equal => "equal",
		Intrinsic.NotEqual => "notEqual",
		_ => mathName(op),
	};
}

export function glslAccessWord(a: Access): string {
	return match (a) {
		Access.Read => "readonly ",
		Access.Write => "writeonly ",
		Access.ReadWrite => "",
	};
}

// The keywords and reserved words of GLSL 4.60 and ES 3.00 that a printed name keeps clear of.
export function glslKeywords(): string[] {
	return [
		"attribute", "const", "uniform", "varying", "buffer", "shared", "coherent", "volatile",
		"restrict", "readonly", "writeonly", "atomic_uint", "layout", "centroid", "flat", "smooth",
		"noperspective", "patch", "sample", "break", "continue", "do", "for", "while", "switch",
		"case", "default", "if", "else", "subroutine", "in", "out", "inout", "float", "double",
		"int", "uint", "void", "bool", "true", "false", "invariant", "precise", "discard", "return",
		"lowp", "mediump", "highp", "precision", "struct", "common", "partition", "active", "asm",
		"class", "union", "enum", "typedef", "template", "this", "resource", "goto", "inline",
		"noinline", "public", "static", "extern", "external", "interface", "long", "short", "half",
		"fixed", "unsigned", "superp", "input", "output", "filter", "sizeof", "cast", "namespace",
		"using",
	];
}

// The built-in functions of GLSL 4.60 and ES 3.00 that a printed name keeps clear of.
export function glslFunctions(): string[] {
	return [
		"radians", "degrees", "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh",
		"asinh", "acosh", "atanh", "pow", "exp", "log", "exp2", "log2", "sqrt", "inversesqrt",
		"abs", "sign", "floor", "trunc", "round", "roundEven", "ceil", "fract", "mod", "modf",
		"min", "max", "clamp", "mix", "step", "smoothstep", "isnan", "isinf", "floatBitsToInt",
		"floatBitsToUint", "intBitsToFloat", "uintBitsToFloat", "fma", "frexp", "ldexp",
		"packUnorm2x16", "packSnorm2x16", "packUnorm4x8", "packSnorm4x8", "unpackUnorm2x16",
		"unpackSnorm2x16", "unpackUnorm4x8", "unpackSnorm4x8", "packHalf2x16", "unpackHalf2x16",
		"packDouble2x32", "unpackDouble2x32", "length", "distance", "dot", "cross", "normalize",
		"ftransform", "faceforward", "reflect", "refract", "matrixCompMult", "outerProduct",
		"transpose", "determinant", "inverse", "lessThan", "lessThanEqual", "greaterThan",
		"greaterThanEqual", "equal", "notEqual", "any", "all", "not", "uaddCarry", "usubBorrow",
		"umulExtended", "imulExtended", "bitfieldExtract", "bitfieldInsert", "bitfieldReverse",
		"bitCount", "findLSB", "findMSB", "textureSize", "textureQueryLod", "textureQueryLevels",
		"textureSamples", "texture", "textureProj", "textureLod", "textureOffset", "texelFetch",
		"texelFetchOffset", "textureProjOffset", "textureLodOffset", "textureProjLod",
		"textureProjLodOffset", "textureGrad", "textureGradOffset", "textureProjGrad",
		"textureProjGradOffset", "textureGather", "textureGatherOffset", "textureGatherOffsets",
		"atomicCounterIncrement", "atomicCounterDecrement", "atomicCounter",
		"atomicAdd", "atomicMin", "atomicMax", "atomicAnd", "atomicOr", "atomicXor",
		"atomicExchange", "atomicCompSwap", "imageSize", "imageSamples", "imageLoad", "imageStore",
		"imageAtomicAdd", "imageAtomicMin", "imageAtomicMax", "imageAtomicAnd", "imageAtomicOr",
		"imageAtomicXor", "imageAtomicExchange", "imageAtomicCompSwap", "dFdx", "dFdy", "fwidth",
		"dFdxFine", "dFdyFine", "fwidthFine", "dFdxCoarse", "dFdyCoarse", "fwidthCoarse",
		"interpolateAtCentroid", "interpolateAtSample", "interpolateAtOffset", "noise1", "noise2",
		"noise3", "noise4", "EmitStreamVertex", "EndStreamPrimitive", "EmitVertex", "EndPrimitive",
		"barrier", "memoryBarrier", "memoryBarrierAtomicCounter", "memoryBarrierBuffer",
		"memoryBarrierShared", "memoryBarrierImage", "groupMemoryBarrier",
	];
}
