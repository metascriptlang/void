export enum Intrinsic {
	Abs,
	Sign,
	Floor,
	Ceil,
	Trunc,
	Round,
	Fract,
	Sqrt,
	InverseSqrt,
	Exp,
	Exp2,
	Log,
	Log2,
	Pow,
	Sin,
	Cos,
	Tan,
	Asin,
	Acos,
	Atan,
	Atan2,
	Sinh,
	Cosh,
	Tanh,
	Asinh,
	Acosh,
	Atanh,
	Ldexp,
	Modf,
	Frexp,
	Degrees,
	Radians,
	Min,
	Max,
	Clamp,
	Saturate,
	Mix,
	Step,
	Smoothstep,
	Fma,
	Dot,
	Cross,
	Length,
	Distance,
	Normalize,
	Reflect,
	Refract,
	FaceForward,
	Transpose,
	Determinant,
	Inverse,
	UpperLeft3x3,
	Select,
	LessThan,
	LessThanEqual,
	GreaterThan,
	GreaterThanEqual,
	Equal,
	NotEqual,
	Any,
	All,
	Dpdx,
	Dpdy,
	Fwidth,
	DpdxCoarse,
	DpdxFine,
	DpdyCoarse,
	DpdyFine,
	FwidthCoarse,
	FwidthFine,
	Bitcast,
	CountOneBits,
	ReverseBits,
	FirstLeadingBit,
	FirstTrailingBit,
	CountLeadingZeros,
	CountTrailingZeros,
	ExtractBits,
	InsertBits,
	Pack4x8Unorm,
	Pack4x8Snorm,
	Pack2x16Unorm,
	Pack2x16Snorm,
	Pack2x16Float,
	Unpack4x8Unorm,
	Unpack4x8Snorm,
	Unpack2x16Unorm,
	Unpack2x16Snorm,
	Unpack2x16Float,
	TextureSample,
	TextureLoad,
	TextureStore,
	TextureDimensions,
	TextureSampleCompare,
	TextureSampleCompareLevel,
	WorkgroupBarrier,
	StorageBarrier,
	AtomicLoad,
	AtomicStore,
	AtomicAdd,
	AtomicSub,
	AtomicMax,
	AtomicMin,
	AtomicAnd,
	AtomicOr,
	AtomicXor,
	AtomicExchange,
	AtomicCompareExchangeWeak,
	TextureSampleLevel,
	TextureSampleBias,
	TextureSampleGrad,
	TextureNumSamples,
	ArrayLength,
	WorkgroupUniformLoad,
	TextureBarrier,
	TextureNumLevels,
	TextureNumLayers,
}

export function isExplicitSample(op: Intrinsic): boolean {
	return op == Intrinsic.TextureSampleLevel || op == Intrinsic.TextureSampleBias ||
		op == Intrinsic.TextureSampleGrad;
}

export function isSampling(op: Intrinsic): boolean {
	return isExplicitSample(op) || op == Intrinsic.TextureSample ||
		op == Intrinsic.TextureSampleCompare || op == Intrinsic.TextureSampleCompareLevel;
}

export function isBitsOp(op: Intrinsic): boolean {
	const at = op as int32;
	return at >= (Intrinsic.CountOneBits as int32) && at <= (Intrinsic.Unpack2x16Float as int32);
}

export function isBitsOnIntegers(op: Intrinsic): boolean {
	return (op as int32) <= (Intrinsic.InsertBits as int32);
}

export function isMixedMath(op: Intrinsic): boolean {
	return op == Intrinsic.Bitcast || op == Intrinsic.Ldexp;
}

export function isAtomic(op: Intrinsic): boolean {
	return match (op) {
		Intrinsic.AtomicLoad | Intrinsic.AtomicStore | Intrinsic.AtomicAdd | Intrinsic.AtomicSub |
		Intrinsic.AtomicMax | Intrinsic.AtomicMin | Intrinsic.AtomicAnd | Intrinsic.AtomicOr |
		Intrinsic.AtomicXor | Intrinsic.AtomicExchange |
		Intrinsic.AtomicCompareExchangeWeak => true,
		_ => false,
	};
}

export function isEffect(op: Intrinsic): boolean {
	return op == Intrinsic.TextureStore || op == Intrinsic.WorkgroupBarrier ||
		op == Intrinsic.StorageBarrier || op == Intrinsic.TextureBarrier ||
		op == Intrinsic.WorkgroupUniformLoad || isAtomic(op) && op != Intrinsic.AtomicLoad;
}

export function isDerivative(op: Intrinsic): boolean {
	return op == Intrinsic.Dpdx || op == Intrinsic.Dpdy || op == Intrinsic.Fwidth ||
		op == Intrinsic.DpdxCoarse || op == Intrinsic.DpdxFine || op == Intrinsic.DpdyCoarse ||
		op == Intrinsic.DpdyFine || op == Intrinsic.FwidthCoarse || op == Intrinsic.FwidthFine;
}

export function isFragmentOnly(op: Intrinsic): boolean {
	return isDerivative(op) || op == Intrinsic.TextureSampleBias ||
		op == Intrinsic.TextureSampleCompare;
}

export function isComputeOnly(op: Intrinsic): boolean {
	return op == Intrinsic.WorkgroupBarrier || op == Intrinsic.StorageBarrier ||
		op == Intrinsic.TextureBarrier || op == Intrinsic.WorkgroupUniformLoad;
}
