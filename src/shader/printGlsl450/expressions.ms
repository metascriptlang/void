import {
	BinaryOp,
	ExprKind,
	Intrinsic,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	UnaryOp,
	isAtomic,
} from "../ir";
import {
	binaryOperator,
	glslAtomicName,
	glslBitcast,
	glslBits,
	glslMathName,
	repeatedBitsOperand,
	splitMember,
} from "../spelling";
import { Glsl450, broken, columnName, ioName, isTwoRowMatrix, splitAt, typeName } from "./dialect";
import { compared, fetched, imageAt, sampled } from "./textures";

function blockMemberText(this p: Glsl450, e: ShaderExpr): string {
	const owner = p.module.structs[p.module.resources[e.index].type.structIndex];
	const name = owner.members[e.member].name;
	if (!isTwoRowMatrix(e.type)) { return name; }
	let columns: string[] = [];
	for (let c: int32 = 0; c < e.type.columns; c++) { columns.push(columnName(name, c)); }
	return p.typeName(e.type) + "(" + columns.join(", ") + ")";
}

function splitField(e: ShaderExpr): boolean {
	const kind = e.operands[0].type.kind;
	return kind == ShaderTypeKind.ModfResult || kind == ShaderTypeKind.FrexpResult;
}

export function atomicText(e: ShaderExpr, args: string[]): string {
	const unsigned = e.operands[0].type.scalar == ScalarKind.U32;
	const rest = match (e.intrinsic) {
		Intrinsic.AtomicLoad => unsigned ? "0u" : "0",
		Intrinsic.AtomicSub => "-(" + args[1] + ")",
		Intrinsic.AtomicStore | Intrinsic.AtomicAdd | Intrinsic.AtomicMax | Intrinsic.AtomicMin |
			Intrinsic.AtomicAnd | Intrinsic.AtomicOr | Intrinsic.AtomicXor |
			Intrinsic.AtomicExchange | Intrinsic.AtomicCompareExchangeWeak =>
			args.slice(1).join(", "),
		_ => { broken(e.intrinsic.toString() + " is no GLSL atomic expression"); },
	};
	return glslAtomicName(e.intrinsic) + "(" + args[0] + ", " + rest + ")";
}

function integerText(value: float64): string {
	return String(value as int64);
}

function literalText(e: ShaderExpr): string {
	if (e.type.scalar == ScalarKind.Bool) { return e.value != 0.0 ? "true" : "false"; }
	if (e.type.scalar != ScalarKind.F32) { return integerText(e.value); }
	const text = String(e.value);
	return text.indexOf(".") >= 0 || text.indexOf("e") >= 0 ? text : text + ".0";
}

function isIntegerScalar(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Scalar &&
		(t.scalar == ScalarKind.I32 || t.scalar == ScalarKind.U32);
}

export function value(this p: Glsl450, e: ShaderExpr): string {
	if (e.kind == ExprKind.Binary) {
		const left = e.operands[0];
		const right = e.operands[1];
		if (e.binary == BinaryOp.Mod && !isIntegerScalar(left.type)) {
			const leftText = p.expr(left);
			const rightText = p.expr(right);
			return leftText + " - " + rightText + " * trunc(" + leftText + " / " + rightText +
				")";
		}
		return p.expr(left) + " " + binaryOperator(e.binary) + " " + p.expr(right);
	}
	if (e.kind == ExprKind.Unary) {
		const operand = e.operands[0];
		if (e.unary == UnaryOp.Not && operand.type.kind == ShaderTypeKind.Vector &&
			operand.type.scalar == ScalarKind.Bool) {
			return "not(" + p.expr(operand) + ")";
		}
		const op = e.unary == UnaryOp.Negate ? "-" :
			operand.type.scalar == ScalarKind.Bool ? "!" : "~";
		return op +
			(operand.kind == ExprKind.Unary ? "(" + p.value(operand) + ")" : p.expr(operand));
	}
	if (e.kind == ExprKind.Conditional) {
		return p.expr(e.operands[0]) + " ? " + p.expr(e.operands[1]) + " : " +
			p.expr(e.operands[2]);
	}
	return p.expr(e);
}

function listed(this p: Glsl450, args: ShaderExpr[]): string {
	return "(" + args.map((a) => p.expr(a)).join(", ") + ")";
}

function swizzle(e: ShaderExpr): string {
	const letters = e.rgba ? "rgba" : "xyzw";
	let text = "";
	for (const c of e.components) { text += letters.slice(c, c + 1); }
	return text;
}

export function expr(this p: Glsl450, e: ShaderExpr): string {
	const m = p.module;
	return match (e.kind) {
		ExprKind.Literal => literalText(e),
		ExprKind.Unary => e.unary == UnaryOp.Negate && e.operands[0].kind == ExprKind.Literal ?
			"-" + literalText(e.operands[0]) : "(" + p.value(e) + ")",
		ExprKind.Binary | ExprKind.Conditional => "(" + p.value(e) + ")",
		ExprKind.Local => p.localNames[p.fn][e.index],
		ExprKind.Param => p.paramNames[p.fn][e.index],
		ExprKind.Constant => p.constantNames[e.index],
		ExprKind.Io => p.ioName(e.index),
		ExprKind.Resource => m.resources[e.index].name,
		ExprKind.Workgroup => p.workgroupNames[e.index],
		ExprKind.Private => {
			broken("private variable '" + m.privates[e.index].name + "' has no GLSL 450 form");
		},
		ExprKind.BlockMember => p.blockMemberText(e),
		ExprKind.Call => p.functionNames[e.index] + p.listed(e.operands),
		ExprKind.Intrinsic => p.intrinsic(e),
		ExprKind.Construct => p.typeName(e.type) + p.listed(e.operands),
		ExprKind.Convert => e.type.kind == ShaderTypeKind.Scalar &&
			e.type.scalar == ScalarKind.U32 && e.operands[0].kind == ExprKind.Literal ?
			integerText(e.operands[0].value) + "u" :
			p.typeName(e.type) + "(" + p.value(e.operands[0]) + ")",
		ExprKind.Field => splitField(e) ?
			p.expr(e.operands[0]) + "." + splitMember(e.operands[0].type, e.index) :
			e.operands[0].type.kind == ShaderTypeKind.ExchangeResult ?
			p.expr(e.operands[0]) + (e.index == 0 ? ".old_value" : ".exchanged") :
			p.expr(e.operands[0]) + "." + p.structFields[e.operands[0].type.structIndex][e.index],
		ExprKind.Swizzle => p.expr(e.operands[0]) + "." + swizzle(e),
		ExprKind.Index => p.expr(e.operands[0]) + "[" + p.value(e.operands[1]) + "]",
	};
}

function intrinsicName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.Saturate => "clamp",
		Intrinsic.Inverse => "inverse",
		Intrinsic.UpperLeft3x3 => "mat3",
		Intrinsic.Select => "mix",
		Intrinsic.TextureSample => "texture",
		Intrinsic.TextureLoad => "texelFetch",
		Intrinsic.TextureStore => "imageStore",
		Intrinsic.TextureDimensions => "textureSize",
		Intrinsic.TextureNumSamples => "textureSamples",
		Intrinsic.TextureSampleCompare => "texture",
		Intrinsic.TextureSampleCompareLevel | Intrinsic.TextureSampleLevel => "textureLod",
		Intrinsic.TextureSampleBias => "texture",
		Intrinsic.TextureSampleGrad => "textureGrad",
		Intrinsic.WorkgroupBarrier | Intrinsic.StorageBarrier => "barrier",
		Intrinsic.AtomicLoad | Intrinsic.AtomicStore | Intrinsic.AtomicAdd | Intrinsic.AtomicSub |
			Intrinsic.AtomicMax | Intrinsic.AtomicMin | Intrinsic.AtomicAnd | Intrinsic.AtomicOr |
			Intrinsic.AtomicXor | Intrinsic.AtomicExchange |
			Intrinsic.AtomicCompareExchangeWeak => glslAtomicName(op),
		_ => glslMathName(op),
	};
}

function callsFunction(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Call || e.operands.some((o) => callsFunction(o));
}

function bitsText(this p: Glsl450, e: ShaderExpr, args: string[]): string {
	const at = repeatedBitsOperand(e.intrinsic);
	if (at >= 0 && callsFunction(e.operands[at])) {
		broken(e.intrinsic.toString() +
			" prints its offset twice, and the offset calls a function");
	}
	return glslBits(e.intrinsic, args, p.typeName(e.type), e.type.scalar == ScalarKind.U32);
}

function intrinsic(this p: Glsl450, e: ShaderExpr): string {
	const args = e.operands.map((a) => p.expr(a));
	const all = "(" + args.join(", ") + ")";
	return match (e.intrinsic) {
		Intrinsic.CountOneBits | Intrinsic.FirstLeadingBit | Intrinsic.FirstTrailingBit |
			Intrinsic.CountLeadingZeros | Intrinsic.CountTrailingZeros | Intrinsic.ExtractBits |
			Intrinsic.InsertBits => p.bitsText(e, args),
		Intrinsic.Bitcast => glslBitcast(e.operands[0].type.scalar, e.type.scalar,
			p.typeName(e.type), args[0]),
		Intrinsic.Saturate => "clamp(" + args[0] + ", 0.0, 1.0)",
		Intrinsic.Modf | Intrinsic.Frexp => p.splitHelpers[p.splitAt(e.type)] + all,
		Intrinsic.Select => e.operands[2].type.kind == ShaderTypeKind.Vector ? "mix" + all :
			"(" + args[2] + " ? " + args[1] + " : " + args[0] + ")",
		Intrinsic.TextureDimensions | Intrinsic.TextureLoad | Intrinsic.TextureNumSamples |
			Intrinsic.TextureNumLevels | Intrinsic.TextureNumLayers => p.fetched(e, args),
		Intrinsic.TextureStore => "imageStore(" + args[0] + ", " + imageAt(e, args) + ", " +
			args[args.length - 1] + ")",
		Intrinsic.TextureSampleCompare | Intrinsic.TextureSampleCompareLevel => compared(e, args),
		Intrinsic.TextureSample | Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias |
			Intrinsic.TextureSampleGrad => sampled(e, args, intrinsicName(e.intrinsic)),
		// A compute barrier() carries workgroup-memory semantics, while the OpMemoryBarrier
		// of memoryBarrierShared() is refused by a WGSL reader (measured).
		Intrinsic.WorkgroupBarrier => "barrier()",
		Intrinsic.StorageBarrier => "memoryBarrierBuffer(); barrier()",
		Intrinsic.TextureBarrier => "memoryBarrierImage(); barrier()",
		Intrinsic.WorkgroupUniformLoad => args[0],
		Intrinsic.ArrayLength => e.type.scalar == ScalarKind.I32 ? args[0] + ".length()" :
			p.typeName(e.type) + "(" + args[0] + ".length())",
		Intrinsic.AtomicCompareExchangeWeak => {
			broken("AtomicCompareExchangeWeak outside a local's initializer or a statement of " +
				"its own: atomicCompSwap returns only the old value");
		},
		_ => isAtomic(e.intrinsic) ? atomicText(e, args) : intrinsicName(e.intrinsic) + all,
	};
}
