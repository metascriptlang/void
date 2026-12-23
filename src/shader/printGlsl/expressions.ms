import {
	BinaryOp,
	ExprKind,
	Intrinsic,
	ResourceKind,
	ScalarKind,
	ShaderExpr,
	ShaderTypeKind,
	UnaryOp,
	isAtomic,
} from "../ir";
import {
	binaryOperator,
	glslBitcast,
	glslBits,
	glslMathName,
	repeatedBitsOperand,
} from "../spelling";
import { isScalarKind, isSquareMatrix, lanes } from "../print/shaderPrinter";
import { repeated, scalarLiteral } from "../print/allmanPrinter";
import { GlslPrinter, WORKGROUP_BARRIER } from "./glslPrinter";
import {
	compareOf,
	explicitSampleOf,
	layersOf,
	levelsOf,
	loadOf,
	sampleOf,
	samplesOf,
	sizeOf,
	storeOf,
} from "./textures";
import { indexText, memberText } from "./uniformBlocks";
import { atomicText } from "./atomics";
import { ioText } from "./stageIo";

function literalText(this p: GlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const one = scalarLiteral(t.scalar, e.value);
	return match (t.kind) {
		ShaderTypeKind.Scalar => one,
		ShaderTypeKind.Vector => p.typeName(t) + "(" + one + ")",
		ShaderTypeKind.Matrix => p.typeName(t) + "(" +
			repeated("vec" + String(t.rows) + "(" + one + ")", t.columns) + ")",
		_ => p.fail("a literal of " + t.kind.toString()),
	};
}

function notOfVector(e: ShaderExpr): boolean {
	const t = e.operands[0].type;
	return e.unary == UnaryOp.Not && t.kind == ShaderTypeKind.Vector && t.scalar == ScalarKind.Bool;
}

function binaryText(this p: GlslPrinter, e: ShaderExpr): string {
	const a = e.operands[0];
	const b = e.operands[1];
	const op = binaryOperator(e.binary);
	if (e.binary == BinaryOp.Mod) { return p.remainder(a, b); }
	const folds = e.type.kind == ShaderTypeKind.Scalar && a.type.kind == ShaderTypeKind.Vector;
	if (folds && e.binary != BinaryOp.Equal && e.binary != BinaryOp.NotEqual) {
		return p.fail("'" + op + "' of two vectors into one bool");
	}
	return p.operand(a) + " " + op + " " + p.operand(b);
}

function intrinsicName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.DpdxCoarse | Intrinsic.DpdxFine => "dFdx",
		Intrinsic.DpdyCoarse | Intrinsic.DpdyFine => "dFdy",
		Intrinsic.FwidthCoarse | Intrinsic.FwidthFine => "fwidth",
		_ => glslMathName(op),
	};
}

// WebGPU's y runs down the picture and dFdy up the window.
function namedCall(this p: GlslPrinter, name: string, args: string): string {
	const call = name + "(" + args + ")";
	return name == "dFdy" ? "(-" + p.targetRows("x") + " * " + call + ")" : call;
}

function selectText(this p: GlslPrinter, e: ShaderExpr): string {
	const [falseValue, trueValue, condition] = [e.operands[0], e.operands[1], e.operands[2]];
	if (condition.type.kind == ShaderTypeKind.Vector) {
		if (isScalarKind(e.type, ScalarKind.F32)) {
			return "mix(" + p.expr(falseValue) + ", " + p.expr(trueValue) + ", " +
				p.expr(condition) + ")";
		}
		p.pure("select", [falseValue, trueValue, condition]);
		const parts = [condition, trueValue, falseValue].map((o) => p.postfixBase(o));
		let picked: string[] = [];
		for (let i = 0; i < e.type.rows; i++) {
			const lane = "." + lanes(i as int32, 1);
			picked.push(parts[0] + lane + " ? " + parts[1] + lane + " : " + parts[2] + lane);
		}
		return p.typeName(e.type) + "(" + picked.join(", ") + ")";
	}
	p.pure("select", [falseValue, trueValue]);
	return "(" + p.ternary(condition, trueValue, falseValue) + ")";
}

function bitsText(this p: GlslPrinter, e: ShaderExpr): string {
	if (p.es) {
		return p.fail(e.intrinsic.toString() + " is not in GLSL ES 3.00 (ES 3.10 has it)");
	}
	const at = repeatedBitsOperand(e.intrinsic);
	if (at >= 0) { p.pure(e.intrinsic.toString(), [e.operands[at]]); }
	return glslBits(e.intrinsic, e.operands.map((o) => p.expr(o)), p.typeName(e.type),
		e.type.scalar == ScalarKind.U32);
}

function intrinsicText(this p: GlslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	return match (e.intrinsic) {
		Intrinsic.Sign => p.converted("sign(" + p.args(o) + ")", p.typeName(o[0].type),
			e.type),
		Intrinsic.CountOneBits | Intrinsic.ReverseBits | Intrinsic.FirstLeadingBit |
			Intrinsic.FirstTrailingBit | Intrinsic.CountLeadingZeros |
			Intrinsic.CountTrailingZeros | Intrinsic.ExtractBits | Intrinsic.InsertBits |
			Intrinsic.Pack4x8Unorm | Intrinsic.Pack4x8Snorm | Intrinsic.Unpack4x8Unorm |
			Intrinsic.Unpack4x8Snorm => p.bitsText(e),
		Intrinsic.Bitcast => glslBitcast(o[0].type.scalar, e.type.scalar,
			p.typeName(e.type), p.expr(o[0])),
		Intrinsic.Ldexp => p.es ? p.fail("Ldexp is not in GLSL ES 3.00 (ES 3.10 has it)") :
			"ldexp(" + p.args(o) + ")",
		Intrinsic.Modf | Intrinsic.Frexp =>
			p.splitNames(e.type, p.splitHelpers) + "(" + p.args(o) + ")",
		Intrinsic.Saturate => "clamp(" + p.args(o) + ", 0.0, 1.0)",
		Intrinsic.Fma => p.es ? "(" + p.operand(o[0]) + " * " +
			p.operand(o[1]) + " + " + p.operand(o[2]) + ")" :
			"fma(" + p.args(o) + ")",
		Intrinsic.Inverse => {
			const t = o[0].type;
			return isSquareMatrix(t) ? "inverse(" + p.args(o) + ")" :
				p.fail("Inverse of a " + t.kind.toString() + " that is no square matrix");
		},
		Intrinsic.UpperLeft3x3 => "mat3(" + p.args(o) + ")",
		Intrinsic.Select => p.selectText(e),
		Intrinsic.TextureSample => p.sampleOf(e),
		Intrinsic.TextureLoad => p.loadOf(e),
		Intrinsic.TextureStore => p.storeOf(e),
		Intrinsic.TextureDimensions => p.sizeOf(e),
		Intrinsic.TextureNumSamples => p.samplesOf(e),
		Intrinsic.TextureNumLevels => p.levelsOf(e),
		Intrinsic.TextureNumLayers => p.layersOf(e),
		Intrinsic.TextureSampleCompare => p.compareOf(e, false),
		Intrinsic.TextureSampleCompareLevel => p.compareOf(e, true),
		Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias | Intrinsic.TextureSampleGrad =>
			p.explicitSampleOf(e),
		Intrinsic.WorkgroupBarrier => WORKGROUP_BARRIER,
		Intrinsic.StorageBarrier => "memoryBarrierBuffer(); barrier()",
		Intrinsic.TextureBarrier => "memoryBarrierImage(); barrier()",
		Intrinsic.WorkgroupUniformLoad => p.expr(o[0]),
		Intrinsic.ArrayLength => p.converted(p.expr(o[0]) + ".length()", "int", e.type),
		Intrinsic.AtomicCompareExchangeWeak => p.es ? p.atomicText(e) :
			p.fail("AtomicCompareExchangeWeak outside a local's initializer: atomicCompSwap " +
				"returns only the old value"),
		_ => isAtomic(e.intrinsic) ? p.atomicText(e) :
			p.namedCall(intrinsicName(e.intrinsic), p.args(o)),
	};
}

function constructText(this p: GlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const args = p.args(e.operands);
	if (t.kind == ShaderTypeKind.Struct) { return p.structNames[t.structIndex] + "(" + args + ")"; }
	if (t.kind == ShaderTypeKind.Array) {
		return p.typeName(t) + p.arraySuffix(t) + "(" + args + ")";
	}
	if (t.kind != ShaderTypeKind.Vector && t.kind != ShaderTypeKind.Matrix) {
		return p.fail("Construct of a " + t.kind.toString());
	}
	if (t.kind == ShaderTypeKind.Matrix && e.operands.length == 1 &&
		e.operands[0].type.kind == ShaderTypeKind.Scalar) {
		return p.fail("a matrix built from one scalar");
	}
	return p.typeName(t) + "(" + args + ")";
}

function resourceText(this p: GlslPrinter, index: int32): string {
	const r = p.module.resources[index];
	return match (r.kind) {
		ResourceKind.UniformBlock => p.fail("uniform block '" + r.name + "' read whole"),
		ResourceKind.StorageBuffer => p.resourceNames[index] + ".data",
		ResourceKind.StorageTexture => p.resourceNames[index],
		_ => p.fail(r.kind.toString() + " '" + r.name + "' outside a texture operation: GL " +
			"samples through combined samplers"),
	};
}

export function expressionText(this p: GlslPrinter, e: ShaderExpr): string {
	return match (e.kind) {
		ExprKind.Literal => p.literalText(e),
		ExprKind.Local | ExprKind.Param | ExprKind.Constant | ExprKind.Workgroup |
			ExprKind.Private => p.declaredName(e),
		ExprKind.Io => p.ioText(e.index),
		ExprKind.Resource => p.resourceText(e.index),
		ExprKind.BlockMember => p.memberText(e),
		ExprKind.Unary => notOfVector(e) ? "not(" + p.expr(e.operands[0]) + ")" : p.unaryText(e),
		ExprKind.Binary => p.binaryText(e),
		ExprKind.Conditional => p.ternary(e.operands[0], e.operands[1], e.operands[2]),
		ExprKind.Call => p.functionNames[e.index] + "(" + p.args(e.operands) + ")",
		ExprKind.Intrinsic => p.intrinsicText(e),
		ExprKind.Construct => p.constructText(e),
		ExprKind.Convert => p.conversion(e),
		ExprKind.Field => p.fieldText(e),
		ExprKind.Swizzle => p.swizzled(e),
		ExprKind.Index => p.indexText(e),
	};
}
