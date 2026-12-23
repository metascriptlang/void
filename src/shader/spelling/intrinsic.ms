import { BinaryOp, Intrinsic } from "../ir";

export function isComponentCompare(op: Intrinsic): boolean {
	return op == Intrinsic.LessThan || op == Intrinsic.LessThanEqual ||
		op == Intrinsic.GreaterThan || op == Intrinsic.GreaterThanEqual ||
		op == Intrinsic.Equal || op == Intrinsic.NotEqual;
}

// The operator that spells a componentwise test where the target compares vectors by operator.
export function componentCompare(op: Intrinsic): BinaryOp {
	if (op == Intrinsic.LessThan) { return BinaryOp.Less; }
	if (op == Intrinsic.LessThanEqual) { return BinaryOp.LessEqual; }
	if (op == Intrinsic.GreaterThan) { return BinaryOp.Greater; }
	if (op == Intrinsic.GreaterThanEqual) { return BinaryOp.GreaterEqual; }
	if (op == Intrinsic.Equal) { return BinaryOp.Equal; }
	if (op == Intrinsic.NotEqual) { return BinaryOp.NotEqual; }
	unspelled("componentwise test", op);
}

export function unspelled(what: string, op: Intrinsic): never {
	throw new Error("internal: no " + what + " spelling for " + op.toString());
}

export function isMath(op: Intrinsic): boolean {
	return match (op) {
		Intrinsic.Inverse | Intrinsic.UpperLeft3x3 | Intrinsic.Select | Intrinsic.LessThan |
			Intrinsic.LessThanEqual | Intrinsic.GreaterThan | Intrinsic.GreaterThanEqual |
			Intrinsic.Equal | Intrinsic.NotEqual |
			Intrinsic.TextureSample | Intrinsic.TextureLoad | Intrinsic.TextureStore |
			Intrinsic.TextureDimensions | Intrinsic.TextureNumSamples | Intrinsic.ArrayLength |
			Intrinsic.TextureNumLevels | Intrinsic.TextureNumLayers |
			Intrinsic.WorkgroupUniformLoad | Intrinsic.TextureBarrier |
			Intrinsic.TextureSampleCompare | Intrinsic.TextureSampleCompareLevel |
			Intrinsic.TextureSampleLevel |
			Intrinsic.TextureSampleBias | Intrinsic.TextureSampleGrad | Intrinsic.WorkgroupBarrier |
			Intrinsic.StorageBarrier | Intrinsic.AtomicLoad | Intrinsic.AtomicStore |
			Intrinsic.AtomicAdd | Intrinsic.AtomicSub | Intrinsic.AtomicMax | Intrinsic.AtomicMin |
			Intrinsic.AtomicAnd | Intrinsic.AtomicOr | Intrinsic.AtomicXor |
			Intrinsic.AtomicExchange | Intrinsic.AtomicCompareExchangeWeak => false,
		Intrinsic.Abs | Intrinsic.Sign | Intrinsic.Floor | Intrinsic.Ceil | Intrinsic.Trunc |
			Intrinsic.Round | Intrinsic.Fract | Intrinsic.Sqrt | Intrinsic.InverseSqrt |
			Intrinsic.Exp | Intrinsic.Exp2 | Intrinsic.Log | Intrinsic.Log2 | Intrinsic.Pow |
			Intrinsic.Sin | Intrinsic.Cos | Intrinsic.Tan | Intrinsic.Asin | Intrinsic.Acos |
			Intrinsic.Atan | Intrinsic.Atan2 | Intrinsic.Sinh | Intrinsic.Cosh | Intrinsic.Tanh |
			Intrinsic.Asinh | Intrinsic.Acosh | Intrinsic.Atanh | Intrinsic.Ldexp | Intrinsic.Modf |
			Intrinsic.Frexp | Intrinsic.Degrees | Intrinsic.Radians | Intrinsic.Min |
			Intrinsic.Max | Intrinsic.Clamp | Intrinsic.Saturate | Intrinsic.Mix | Intrinsic.Step |
			Intrinsic.Smoothstep | Intrinsic.Fma | Intrinsic.Dot | Intrinsic.Cross |
			Intrinsic.Length | Intrinsic.Distance | Intrinsic.Normalize | Intrinsic.Reflect |
			Intrinsic.Refract | Intrinsic.FaceForward | Intrinsic.Transpose |
			Intrinsic.Determinant | Intrinsic.Any | Intrinsic.All | Intrinsic.Dpdx |
			Intrinsic.Dpdy | Intrinsic.Fwidth | Intrinsic.DpdxCoarse | Intrinsic.DpdxFine |
			Intrinsic.DpdyCoarse | Intrinsic.DpdyFine | Intrinsic.FwidthCoarse |
			Intrinsic.FwidthFine | Intrinsic.Bitcast | Intrinsic.CountOneBits |
			Intrinsic.ReverseBits | Intrinsic.FirstLeadingBit | Intrinsic.FirstTrailingBit |
			Intrinsic.CountLeadingZeros | Intrinsic.CountTrailingZeros | Intrinsic.ExtractBits |
			Intrinsic.InsertBits | Intrinsic.Pack4x8Unorm | Intrinsic.Pack4x8Snorm |
			Intrinsic.Pack2x16Unorm | Intrinsic.Pack2x16Snorm | Intrinsic.Pack2x16Float |
			Intrinsic.Unpack4x8Unorm | Intrinsic.Unpack4x8Snorm | Intrinsic.Unpack2x16Unorm |
			Intrinsic.Unpack2x16Snorm | Intrinsic.Unpack2x16Float => true,
	};
}

export function mathName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.Abs => "abs",
		Intrinsic.Sign => "sign",
		Intrinsic.Floor => "floor",
		Intrinsic.Ceil => "ceil",
		Intrinsic.Trunc => "trunc",
		Intrinsic.Round => "round",
		Intrinsic.Fract => "fract",
		Intrinsic.Sqrt => "sqrt",
		Intrinsic.InverseSqrt => "inversesqrt",
		Intrinsic.Exp => "exp",
		Intrinsic.Exp2 => "exp2",
		Intrinsic.Log => "log",
		Intrinsic.Log2 => "log2",
		Intrinsic.Pow => "pow",
		Intrinsic.Sin => "sin",
		Intrinsic.Cos => "cos",
		Intrinsic.Tan => "tan",
		Intrinsic.Asin => "asin",
		Intrinsic.Acos => "acos",
		Intrinsic.Atan => "atan",
		Intrinsic.Atan2 => "atan2",
		Intrinsic.Sinh => "sinh",
		Intrinsic.Cosh => "cosh",
		Intrinsic.Tanh => "tanh",
		Intrinsic.Asinh => "asinh",
		Intrinsic.Acosh => "acosh",
		Intrinsic.Atanh => "atanh",
		Intrinsic.Ldexp => "ldexp",
		Intrinsic.Modf => "modf",
		Intrinsic.Frexp => "frexp",
		Intrinsic.Degrees => "degrees",
		Intrinsic.Radians => "radians",
		Intrinsic.Min => "min",
		Intrinsic.Max => "max",
		Intrinsic.Clamp => "clamp",
		Intrinsic.Saturate => "saturate",
		Intrinsic.Mix => "mix",
		Intrinsic.Step => "step",
		Intrinsic.Smoothstep => "smoothstep",
		Intrinsic.Fma => "fma",
		Intrinsic.Dot => "dot",
		Intrinsic.Cross => "cross",
		Intrinsic.Length => "length",
		Intrinsic.Distance => "distance",
		Intrinsic.Normalize => "normalize",
		Intrinsic.Reflect => "reflect",
		Intrinsic.Refract => "refract",
		Intrinsic.FaceForward => "faceforward",
		Intrinsic.Transpose => "transpose",
		Intrinsic.Determinant => "determinant",
		Intrinsic.Any => "any",
		Intrinsic.All => "all",
		Intrinsic.Dpdx => "dFdx",
		Intrinsic.Dpdy => "dFdy",
		Intrinsic.Fwidth => "fwidth",
		Intrinsic.DpdxCoarse => "dFdxCoarse",
		Intrinsic.DpdxFine => "dFdxFine",
		Intrinsic.DpdyCoarse => "dFdyCoarse",
		Intrinsic.DpdyFine => "dFdyFine",
		Intrinsic.FwidthCoarse => "fwidthCoarse",
		Intrinsic.FwidthFine => "fwidthFine",
		Intrinsic.Bitcast => "bitcast",
		Intrinsic.CountOneBits => "bitCount",
		Intrinsic.ReverseBits => "bitfieldReverse",
		Intrinsic.FirstLeadingBit => "findMSB",
		Intrinsic.FirstTrailingBit => "findLSB",
		Intrinsic.CountLeadingZeros => "countLeadingZeros",
		Intrinsic.CountTrailingZeros => "countTrailingZeros",
		Intrinsic.ExtractBits => "bitfieldExtract",
		Intrinsic.InsertBits => "bitfieldInsert",
		Intrinsic.Pack4x8Unorm => "packUnorm4x8",
		Intrinsic.Pack4x8Snorm => "packSnorm4x8",
		Intrinsic.Pack2x16Unorm => "packUnorm2x16",
		Intrinsic.Pack2x16Snorm => "packSnorm2x16",
		Intrinsic.Pack2x16Float => "packHalf2x16",
		Intrinsic.Unpack4x8Unorm => "unpackUnorm4x8",
		Intrinsic.Unpack4x8Snorm => "unpackSnorm4x8",
		Intrinsic.Unpack2x16Unorm => "unpackUnorm2x16",
		Intrinsic.Unpack2x16Snorm => "unpackSnorm2x16",
		Intrinsic.Unpack2x16Float => "unpackHalf2x16",
		_ => { unspelled("math", op); },
	};
}

export function isNarrowBits(op: Intrinsic): boolean {
	return op == Intrinsic.CountOneBits || op == Intrinsic.FirstLeadingBit ||
		op == Intrinsic.FirstTrailingBit;
}

// The operand of a bit builtin that a printer repeats.
export function repeatedBitsOperand(op: Intrinsic): int32 {
	return op == Intrinsic.ExtractBits ? 1 : op == Intrinsic.InsertBits ? 2 : -1;
}
