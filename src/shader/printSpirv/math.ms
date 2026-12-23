import {
	Intrinsic,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	scalarType,
	vectorType,
} from "../ir";
import { Capability, GlslStd, Op } from "./instructions";
import { Spirv, fail, intConstant, need } from "./spirv";
import { typeId } from "./types";
import { ext, typed } from "./code";
import { scalarConstant, splat } from "./constants";
import { turnedDerivative } from "./turn";

function standard(op: Intrinsic): GlslStd | null {
	return match (op) {
		Intrinsic.Round => GlslStd.RoundEven,
		Intrinsic.Trunc => GlslStd.Trunc,
		Intrinsic.Floor => GlslStd.Floor,
		Intrinsic.Ceil => GlslStd.Ceil,
		Intrinsic.Fract => GlslStd.Fract,
		Intrinsic.Radians => GlslStd.Radians,
		Intrinsic.Degrees => GlslStd.Degrees,
		Intrinsic.Sin => GlslStd.Sin,
		Intrinsic.Cos => GlslStd.Cos,
		Intrinsic.Tan => GlslStd.Tan,
		Intrinsic.Asin => GlslStd.Asin,
		Intrinsic.Acos => GlslStd.Acos,
		Intrinsic.Atan => GlslStd.Atan,
		Intrinsic.Sinh => GlslStd.Sinh,
		Intrinsic.Cosh => GlslStd.Cosh,
		Intrinsic.Tanh => GlslStd.Tanh,
		Intrinsic.Asinh => GlslStd.Asinh,
		Intrinsic.Acosh => GlslStd.Acosh,
		Intrinsic.Atanh => GlslStd.Atanh,
		Intrinsic.Atan2 => GlslStd.Atan2,
		Intrinsic.Pow => GlslStd.Pow,
		Intrinsic.Exp => GlslStd.Exp,
		Intrinsic.Log => GlslStd.Log,
		Intrinsic.Exp2 => GlslStd.Exp2,
		Intrinsic.Log2 => GlslStd.Log2,
		Intrinsic.Sqrt => GlslStd.Sqrt,
		Intrinsic.InverseSqrt => GlslStd.InverseSqrt,
		Intrinsic.Determinant => GlslStd.Determinant,
		Intrinsic.Mix => GlslStd.FMix,
		Intrinsic.Step => GlslStd.Step,
		Intrinsic.Smoothstep => GlslStd.SmoothStep,
		Intrinsic.Fma => GlslStd.Fma,
		Intrinsic.Ldexp => GlslStd.Ldexp,
		Intrinsic.Modf => GlslStd.ModfStruct,
		Intrinsic.Frexp => GlslStd.FrexpStruct,
		Intrinsic.Pack4x8Snorm => GlslStd.PackSnorm4x8,
		Intrinsic.Pack4x8Unorm => GlslStd.PackUnorm4x8,
		Intrinsic.Pack2x16Snorm => GlslStd.PackSnorm2x16,
		Intrinsic.Pack2x16Unorm => GlslStd.PackUnorm2x16,
		Intrinsic.Pack2x16Float => GlslStd.PackHalf2x16,
		Intrinsic.Unpack2x16Snorm => GlslStd.UnpackSnorm2x16,
		Intrinsic.Unpack2x16Unorm => GlslStd.UnpackUnorm2x16,
		Intrinsic.Unpack2x16Float => GlslStd.UnpackHalf2x16,
		Intrinsic.Unpack4x8Snorm => GlslStd.UnpackSnorm4x8,
		Intrinsic.Unpack4x8Unorm => GlslStd.UnpackUnorm4x8,
		Intrinsic.Length => GlslStd.Length,
		Intrinsic.Distance => GlslStd.Distance,
		Intrinsic.Cross => GlslStd.Cross,
		Intrinsic.Normalize => GlslStd.Normalize,
		Intrinsic.FaceForward => GlslStd.FaceForward,
		Intrinsic.Reflect => GlslStd.Reflect,
		Intrinsic.Refract => GlslStd.Refract,
		Intrinsic.FirstTrailingBit => GlslStd.FindILsb,
		_ => null,
	};
}

function bits(this p: Spirv, e: ShaderExpr, args: int32[]): int32 {
	const insert = e.intrinsic == Intrinsic.InsertBits;
	const u32 = scalarType(ScalarKind.U32);
	const width = p.intConstant(ScalarKind.U32, 32);
	const offset = p.ext(u32, GlslStd.UMin, [args[insert ? 2 : 1], width]);
	const room = p.typed(Op.ISub, p.typeId(u32), [width, offset]);
	const count = p.ext(u32, GlslStd.UMin, [args[insert ? 3 : 2], room]);
	const type = p.typeId(e.type);
	if (insert) { return p.typed(Op.BitFieldInsert, type, [args[0], args[1], offset, count]); }
	const signed = e.operands[0].type.scalar == ScalarKind.I32;
	return p.typed(signed ? Op.BitFieldSExtract : Op.BitFieldUExtract, type,
		[args[0], offset, count]);
}

function spreads(op: Intrinsic): boolean {
	return op == Intrinsic.Min || op == Intrinsic.Max || op == Intrinsic.Clamp ||
		op == Intrinsic.Mix || op == Intrinsic.Step || op == Intrinsic.Smoothstep ||
		op == Intrinsic.Fma || op == Intrinsic.Pow || op == Intrinsic.Atan2;
}

function widened(this p: Spirv, e: ShaderExpr): int32[] {
	const rows = e.type.rows;
	const spread = spreads(e.intrinsic) && e.type.kind == ShaderTypeKind.Vector;
	return e.operands.map((a) => {
		const x = p.value(a);
		return spread && a.type.kind == ShaderTypeKind.Scalar ?
			p.splat(vectorType(a.type.scalar, rows), x) : x;
	});
}

function clamped(this p: Spirv, t: ShaderType, s: ScalarKind, args: int32[]): int32 {
	if (s == ScalarKind.F32) { return p.ext(t, GlslStd.FClamp, args); }
	const signed = s == ScalarKind.I32;
	const raised = p.ext(t, signed ? GlslStd.SMax : GlslStd.UMax, [args[0], args[1]]);
	return p.ext(t, signed ? GlslStd.SMin : GlslStd.UMin, [raised, args[2]]);
}

function saturated(this p: Spirv, t: ShaderType, x: int32): int32 {
	const zero = p.splat(t, p.scalarConstant(ScalarKind.F32, 0.0));
	const one = p.splat(t, p.scalarConstant(ScalarKind.F32, 1.0));
	return p.ext(t, GlslStd.FClamp, [x, zero, one]);
}

function controlledDerivative(this p: Spirv, op: Intrinsic, t: ShaderType, x: int32): int32 {
	p.need(Capability.DerivativeControl);
	return match (op) {
		Intrinsic.DpdxFine => p.turnedDerivative(t, x, Op.DPdxFine, Op.DPdyFine, 0),
		Intrinsic.DpdyFine => p.turnedDerivative(t, x, Op.DPdxFine, Op.DPdyFine, 2),
		Intrinsic.DpdxCoarse => p.turnedDerivative(t, x, Op.DPdxCoarse, Op.DPdyCoarse, 0),
		Intrinsic.DpdyCoarse => p.turnedDerivative(t, x, Op.DPdxCoarse, Op.DPdyCoarse, 2),
		Intrinsic.FwidthCoarse => p.typed(Op.FwidthCoarse, p.typeId(t), [x]),
		Intrinsic.FwidthFine => p.typed(Op.FwidthFine, p.typeId(t), [x]),
		_ => p.fail(op.toString() + " is no coarse or fine derivative"),
	};
}

function leadingZeros(this p: Spirv, t: ShaderType, args: int32[]): int32 {
	const highest = p.ext(t, GlslStd.FindUMsb, args);
	return p.typed(Op.ISub, p.typeId(t), [p.splat(t, p.intConstant(t.scalar, 31)), highest]);
}

function trailingZeros(this p: Spirv, t: ShaderType, args: int32[]): int32 {
	const lowest = p.ext(t, GlslStd.FindILsb, args);
	return p.ext(t, GlslStd.UMin, [p.splat(t, p.intConstant(t.scalar, 32)), lowest]);
}

function standardCall(this p: Spirv, op: Intrinsic, t: ShaderType, args: int32[]): int32 {
	const instruction = standard(op);
	return instruction === null ? p.fail(op.toString() + " is not printed yet") :
		p.ext(t, instruction, args);
}

export function math(this p: Spirv, e: ShaderExpr): int32 {
	const op = e.intrinsic;
	const t = e.type;
	const s = e.operands[0].type.scalar;
	const args = p.widened(e);
	const f = s == ScalarKind.F32;
	const i = s == ScalarKind.I32;
	const type = p.typeId(t);
	return match (op) {
		Intrinsic.Abs => f ? p.ext(t, GlslStd.FAbs, args) : i ? p.ext(t, GlslStd.SAbs, args) :
			p.typed(Op.CopyObject, type, args),
		Intrinsic.Sign => f ? p.ext(t, GlslStd.FSign, args) : i ? p.ext(t, GlslStd.SSign, args) :
			p.fail("Sign of a u32"),
		Intrinsic.Min => p.ext(t, f ? GlslStd.FMin : i ? GlslStd.SMin : GlslStd.UMin, args),
		Intrinsic.Max => p.ext(t, f ? GlslStd.FMax : i ? GlslStd.SMax : GlslStd.UMax, args),
		Intrinsic.Clamp => p.clamped(t, s, args),
		Intrinsic.Saturate => p.saturated(t, args[0]),
		Intrinsic.Dot => f ? p.typed(Op.Dot, type, args) :
			p.fail("Dot of integer vectors is not printed yet"),
		Intrinsic.Transpose => p.typed(Op.Transpose, type, args),
		Intrinsic.Dpdx => p.turnedDerivative(t, args[0], Op.DPdx, Op.DPdy, 0),
		Intrinsic.Dpdy => p.turnedDerivative(t, args[0], Op.DPdx, Op.DPdy, 2),
		Intrinsic.Fwidth => p.typed(Op.Fwidth, type, args),
		Intrinsic.DpdxFine | Intrinsic.DpdyFine | Intrinsic.DpdxCoarse | Intrinsic.DpdyCoarse |
			Intrinsic.FwidthCoarse | Intrinsic.FwidthFine => p.controlledDerivative(op, t, args[0]),
		Intrinsic.Bitcast => p.typed(Op.Bitcast, type, args),
		Intrinsic.CountLeadingZeros => p.leadingZeros(t, args),
		Intrinsic.CountTrailingZeros => p.trailingZeros(t, args),
		Intrinsic.CountOneBits => p.typed(Op.BitCount, type, args),
		Intrinsic.ReverseBits => p.typed(Op.BitReverse, type, args),
		Intrinsic.FirstLeadingBit => p.ext(t, i ? GlslStd.FindSMsb : GlslStd.FindUMsb, args),
		Intrinsic.ExtractBits | Intrinsic.InsertBits => p.bits(e, args),
		_ => p.standardCall(op, t, args),
	};
}

export function upperLeft(this p: Spirv, e: ShaderExpr): int32 {
	const source = e.operands[0];
	const whole = p.value(source);
	const wide = p.typeId(vectorType(ScalarKind.F32, source.type.rows));
	const narrow = p.typeId(vectorType(ScalarKind.F32, 3));
	let columns: int32[] = [];
	for (let c: int32 = 0; c < 3; c++) {
		const column = p.typed(Op.CompositeExtract, wide, [whole, c]);
		columns.push(p.typed(Op.VectorShuffle, narrow, [column, column, 0, 1, 2]));
	}
	return p.typed(Op.CompositeConstruct, p.typeId(e.type), columns);
}
