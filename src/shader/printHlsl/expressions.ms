import {
	AssignOp,
	BinaryOp,
	ExprKind,
	Intrinsic,
	ResourceKind,
	ShaderExpr,
	ShaderStmt,
	ShaderTypeKind,
	isAtomic,
} from "../ir";
import { binaryOperator, componentCompare, isComponentCompare, mathName } from "../spelling";
import { repeated, scalarLiteral } from "../print/allmanPrinter";
import { GROUP_BARRIER, HlslPrinter, isMatrix } from "./hlslPrinter";
import {
	compareOf,
	countOf,
	explicitSampleOf,
	lengthOf,
	loadOf,
	sampleOf,
	samplesOf,
	sizeOf,
	storeOf,
} from "./textures";
import {
	bitcastOf,
	bitsOf,
	extractBitsOf,
	insertBitsOf,
	inverseOf,
	packOf,
	polyfillOf,
	splitCall,
} from "./math";

function literalText(this p: HlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const one = scalarLiteral(t.scalar, e.value);
	return match (t.kind) {
		ShaderTypeKind.Scalar => one,
		ShaderTypeKind.Vector => p.typeName(t) + "(" + repeated(one, t.rows) + ")",
		ShaderTypeKind.Matrix => "((" + p.typeName(t) + ")" + one + ")",
		_ => p.fail("a literal of " + t.kind.toString()),
	};
}

function bothSides(this p: HlslPrinter, what: string, sides: ShaderExpr[]): void {
	if (p.anyEffect(sides)) {
		p.fail("'" + what + "' evaluates every operand in HLSL, and one of them has an effect");
	}
}

function blockMemberText(this p: HlslPrinter, e: ShaderExpr): string {
	const columns = p.memberColumns[e.index][e.member];
	return columns.length == 0 ? p.memberNames[e.index][e.member] :
		p.typeName(e.type) + "(" + columns.join(", ") + ")";
}

function product(this p: HlslPrinter, a: ShaderExpr, b: ShaderExpr): string {
	const scalar = a.type.kind == ShaderTypeKind.Scalar || b.type.kind == ShaderTypeKind.Scalar;
	if ((isMatrix(a.type) || isMatrix(b.type)) && !scalar) {
		return "mul(" + p.expr(b) + ", " + p.expr(a) + ")";
	}
	return p.operand(a) + " * " + p.operand(b);
}

function binaryText(this p: HlslPrinter, e: ShaderExpr): string {
	const a = e.operands[0];
	const b = e.operands[1];
	const op = binaryOperator(e.binary);
	if (e.binary == BinaryOp.Mul) { return p.product(a, b); }
	if (e.binary == BinaryOp.Mod) { return p.remainder(a, b); }
	if (e.binary == BinaryOp.LogicalAnd || e.binary == BinaryOp.LogicalOr) {
		p.bothSides(op, [b]);
	}
	const plain = p.operand(a) + " " + op + " " + p.operand(b);
	const folds = e.type.kind == ShaderTypeKind.Scalar && a.type.kind == ShaderTypeKind.Vector;
	if (!folds) { return plain; }
	return match (e.binary) {
		BinaryOp.Equal => "all(" + plain + ")",
		BinaryOp.NotEqual => "any(" + plain + ")",
		_ => p.fail("'" + op + "' of two vectors into one bool"),
	};
}

function intrinsicName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.Fract => "frac",
		Intrinsic.InverseSqrt => "rsqrt",
		Intrinsic.Mix => "lerp",
		Intrinsic.Fma => "mad",
		Intrinsic.Dpdx => "ddx",
		Intrinsic.Dpdy => "ddy",
		Intrinsic.DpdxCoarse => "ddx_coarse",
		Intrinsic.DpdxFine => "ddx_fine",
		Intrinsic.DpdyCoarse => "ddy_coarse",
		Intrinsic.DpdyFine => "ddy_fine",
		_ => mathName(op),
	};
}

function intrinsicText(this p: HlslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	if (isComponentCompare(e.intrinsic)) {
		return "(" + p.operand(o[0]) + " " + binaryOperator(componentCompare(e.intrinsic)) + " " +
			p.operand(o[1]) + ")";
	}
	return match (e.intrinsic) {
		Intrinsic.CountOneBits | Intrinsic.ReverseBits | Intrinsic.FirstLeadingBit |
			Intrinsic.FirstTrailingBit | Intrinsic.CountLeadingZeros |
			Intrinsic.CountTrailingZeros => p.bitsOf(e),
		Intrinsic.ExtractBits => p.extractBitsOf(e),
		Intrinsic.InsertBits => p.insertBitsOf(e),
		Intrinsic.Pack4x8Unorm | Intrinsic.Pack4x8Snorm | Intrinsic.Pack2x16Unorm |
			Intrinsic.Pack2x16Snorm | Intrinsic.Pack2x16Float | Intrinsic.Unpack4x8Unorm |
			Intrinsic.Unpack4x8Snorm | Intrinsic.Unpack2x16Unorm | Intrinsic.Unpack2x16Snorm |
			Intrinsic.Unpack2x16Float => p.packOf(e),
		Intrinsic.Asinh | Intrinsic.Acosh | Intrinsic.Atanh | Intrinsic.FwidthCoarse |
			Intrinsic.FwidthFine => p.polyfillOf(e),
		Intrinsic.Bitcast => p.bitcastOf(e),
		Intrinsic.Modf | Intrinsic.Frexp => p.splitCall(e),
		Intrinsic.Sign => p.converted("sign(" + p.args(o) + ")", "int", e.type),
		Intrinsic.Inverse => p.inverseOf(e),
		Intrinsic.UpperLeft3x3 => "((float3x3)" + p.operand(o[0]) + ")",
		Intrinsic.Select => {
			p.bothSides("select", [o[0], o[1]]);
			return "(" + p.ternary(o[2], o[1], o[0]) + ")";
		},
		Intrinsic.TextureSample => p.sampleOf(e),
		Intrinsic.TextureLoad => p.loadOf(e),
		Intrinsic.TextureStore => p.storeOf(e),
		Intrinsic.TextureDimensions => p.sizeOf(e),
		Intrinsic.TextureNumSamples => p.samplesOf(e),
		Intrinsic.TextureNumLevels => p.countOf(e, "levels"),
		Intrinsic.TextureNumLayers => p.countOf(e, "layers"),
		Intrinsic.TextureSampleCompare => p.compareOf(e, "SampleCmp"),
		Intrinsic.TextureSampleCompareLevel => p.compareOf(e, "SampleCmpLevelZero"),
		Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias | Intrinsic.TextureSampleGrad =>
			p.explicitSampleOf(e),
		Intrinsic.WorkgroupBarrier => GROUP_BARRIER,
		Intrinsic.StorageBarrier | Intrinsic.TextureBarrier => "DeviceMemoryBarrierWithGroupSync()",
		Intrinsic.WorkgroupUniformLoad => p.expr(o[0]),
		Intrinsic.ArrayLength => p.lengthOf(e),
		_ => isAtomic(e.intrinsic) ? p.fail(e.intrinsic.toString() + " inside an expression or " +
			"a for header: Interlocked* hands its result back through an out parameter, so an " +
			"atomic is a statement or a local's initializer") :
			intrinsicName(e.intrinsic) + "(" + p.args(o) + ")",
	};
}

function structMaker(this p: HlslPrinter, structIndex: int32): string {
	const s = p.module.structs[structIndex];
	const typeText = p.structNames[structIndex];
	return p.helper("make " + typeText, "make" + typeText, (n) => {
		const params = s.members.map((f, i) => p.declaration(f.type, "v" + String(i)));
		const sets = s.members.map((f, i) => "    r." + p.fieldNames[structIndex][i] + " = v" +
			String(i) + ";\n");
		return typeText + " " + n + "(" + params.join(", ") + ")\n{\n    " + typeText +
			" r = (" + typeText + ")0;\n" + sets.join("") + "    return r;\n}\n";
	});
}

function constructText(this p: HlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const args = p.args(e.operands);
	return match (t.kind) {
		ShaderTypeKind.Struct => p.structMaker(t.structIndex) + "(" + args + ")",
		ShaderTypeKind.Array =>
			p.fail("an array value outside a local's or constant's initializer"),
		ShaderTypeKind.Vector | ShaderTypeKind.Matrix => {
			const from = e.operands[0].type;
			const splat = e.operands.length == 1 && from.kind == ShaderTypeKind.Scalar;
			if (splat && isMatrix(t)) { return p.fail("a matrix built from one scalar"); }
			return splat || e.operands.length == 1 && isMatrix(from) ?
				"((" + p.typeName(t) + ")" + p.operand(e.operands[0]) + ")" :
				p.typeName(t) + "(" + args + ")";
		},
		_ => p.fail("Construct of a " + t.kind.toString()),
	};
}

function conditionalText(this p: HlslPrinter, e: ShaderExpr): string {
	const [condition, yes, no] = [e.operands[0], e.operands[1], e.operands[2]];
	p.bothSides("?:", [yes, no]);
	if (e.type.kind == ShaderTypeKind.Struct || e.type.kind == ShaderTypeKind.Array) {
		return p.fail("a conditional of a " + e.type.kind.toString());
	}
	return p.ternary(condition, yes, no);
}

function ioText(this p: HlslPrinter, index: int32): string {
	const io = p.module.ios[index];
	return p.ioNames[index] != "" ? p.ioNames[index] :
		p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
}

function resourceName(this p: HlslPrinter, index: int32): string {
	const r = p.module.resources[index];
	return r.kind == ResourceKind.UniformBlock ?
		p.fail("uniform block '" + r.name + "' read whole") : p.resourceNames[index];
}

export function expressionText(this p: HlslPrinter, e: ShaderExpr): string {
	return match (e.kind) {
		ExprKind.Literal => p.literalText(e),
		ExprKind.Local | ExprKind.Param | ExprKind.Constant | ExprKind.Workgroup |
			ExprKind.Private => p.declaredName(e),
		ExprKind.Io => p.ioText(e.index),
		ExprKind.Resource => p.resourceName(e.index),
		ExprKind.BlockMember => p.blockMemberText(e),
		ExprKind.Unary => p.unaryText(e),
		ExprKind.Binary => p.binaryText(e),
		ExprKind.Conditional => p.conditionalText(e),
		ExprKind.Call => p.functionNames[e.index] + "(" + p.args(e.operands) + ")",
		ExprKind.Intrinsic => p.intrinsicText(e),
		ExprKind.Construct => p.constructText(e),
		ExprKind.Convert => p.conversion(e),
		ExprKind.Field => p.fieldText(e),
		ExprKind.Swizzle => p.swizzled(e),
		ExprKind.Index => p.postfixBase(e.operands[0]) + "[" + p.expr(e.operands[1]) + "]",
	};
}

export function assignmentText(this p: HlslPrinter, s: ShaderStmt): string {
	const target = p.expr(s.target);
	const scales = s.assign == AssignOp.Mul && (isMatrix(s.target.type) || isMatrix(s.expr.type));
	if (scales) { return target + " = " + p.product(s.target, s.expr); }
	if (s.assign == AssignOp.Mod) { return target + " = " + p.remainder(s.target, s.expr); }
	return p.compound(target, s);
}
