import {
	BinaryOp,
	ExprKind,
	Intrinsic,
	ScalarKind,
	ShaderExpr,
	ShaderStage,
	ShaderType,
	ShaderTypeKind,
	hasOffset,
	isAtomic,
	isDepthShape,
	isDerivative,
	offsetOf,
	sampleBase,
} from "../ir";
import { withoutSamplers } from "../irWalk";
import { binaryOperator, floatText, isComponentCompare, isIntMin, isMath } from "../spelling";
import { isSquareMatrix, swizzleText } from "../print/shaderPrinter";
import { builtinName } from "./reservedWords";
import { hoists, isHoisted } from "./hoist";
import { WgslPrinter } from "./wgslPrinter";

function scalarLiteral(s: ScalarKind, value: float64): string {
	if (s == ScalarKind.Bool) { return value != 0.0 ? "true" : "false"; }
	if (s == ScalarKind.F32) {
		const text = floatText(value) + "f";
		return value < 0.0 || text.startsWith("-") ? "(" + text + ")" : text;
	}
	if (isIntMin(s, value)) { return "(-2147483647i - 1i)"; }
	const text = String(value as int64) + (s == ScalarKind.I32 ? "i" : "u");
	return value < 0.0 ? "(" + text + ")" : text;
}

function literalText(this p: WgslPrinter, t: ShaderType, value: float64): string {
	return match (t.kind) {
		ShaderTypeKind.Scalar => scalarLiteral(t.scalar, value),
		ShaderTypeKind.Vector => p.typeName(t) + "(" + scalarLiteral(t.scalar, value) + ")",
		_ => p.fail("a literal of a " + t.kind.toString()),
	};
}

function atomicText(this p: WgslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const place = "&" + p.expr(o[0]);
	const rest = o.slice(1).map((a) => ", " + p.expr(a)).join("");
	const name = match (e.intrinsic) {
		Intrinsic.AtomicLoad => "atomicLoad",
		Intrinsic.AtomicStore => "atomicStore",
		Intrinsic.AtomicAdd => "atomicAdd",
		Intrinsic.AtomicSub => "atomicSub",
		Intrinsic.AtomicMax => "atomicMax",
		Intrinsic.AtomicMin => "atomicMin",
		Intrinsic.AtomicAnd => "atomicAnd",
		Intrinsic.AtomicOr => "atomicOr",
		Intrinsic.AtomicXor => "atomicXor",
		Intrinsic.AtomicExchange => "atomicExchange",
		Intrinsic.AtomicCompareExchangeWeak => "atomicCompareExchangeWeak",
		_ => p.fail(e.intrinsic.toString() + " has no WGSL atomic spelling"),
	};
	return name + "(" + place + rest + ")";
}

function derivativeCall(this p: WgslPrinter, name: string, o: ShaderExpr[]): string {
	p.derivatives = true;
	return name + "(" + p.args(o) + ")";
}

function counted(this p: WgslPrinter, call: string, t: ShaderType): string {
	return t.scalar == ScalarKind.U32 ? call : p.typeName(t) + "(" + call + ")";
}

function unfilteredSample(this p: WgslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const level = isDepthShape(o[0].type.shape) ? "0i" : "0.0f";
	return "textureSampleLevel(" + p.args(o.slice(0, sampleBase(e))) + ", " + level +
		(hasOffset(e) ? ", " + p.expr(offsetOf(e)) : "") + ")";
}

function intrinsicText(this p: WgslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const op = e.intrinsic;
	const name = isMath(op) || op == Intrinsic.Select ? builtinName(op) : "";
	if (isDerivative(op)) { p.derivatives = true; }
	if (op == Intrinsic.Bitcast) {
		return "bitcast<" + p.typeName(e.type) + ">(" + p.expr(o[0]) + ")";
	}
	if (name != "") { return name + "(" + p.args(o) + ")"; }
	if (isComponentCompare(op)) { return p.componentCompareText(e); }
	if (op == Intrinsic.TextureLoad && o[0].type.kind == ShaderTypeKind.Texture &&
		withoutSamplers(o).length < 3) {
		return p.fail("textureLoad of a sampled texture takes a level");
	}
	return match (op) {
		Intrinsic.Inverse => isSquareMatrix(e.type) ? p.inverseCall(e) :
			p.fail("inverse of a " + e.type.kind.toString() + " that is no square matrix"),
		Intrinsic.UpperLeft3x3 => p.upperLeftCall(e),
		Intrinsic.TextureSample => p.stage == ShaderStage.Fragment ?
			p.derivativeCall("textureSample", o) : p.unfilteredSample(e),
		Intrinsic.TextureLoad => "textureLoad(" + p.args(withoutSamplers(o)) + ")",
		Intrinsic.TextureStore => "textureStore(" + p.args(o) + ")",
		Intrinsic.TextureDimensions =>
			p.counted("textureDimensions(" + p.args(withoutSamplers(o)) + ")", e.type),
		Intrinsic.TextureNumSamples =>
			p.counted("textureNumSamples(" + p.expr(o[0]) + ")", e.type),
		Intrinsic.TextureNumLevels =>
			p.counted("textureNumLevels(" + p.expr(o[0]) + ")", e.type),
		Intrinsic.TextureNumLayers =>
			p.counted("textureNumLayers(" + p.expr(o[0]) + ")", e.type),
		Intrinsic.ArrayLength => p.counted("arrayLength(&" + p.expr(o[0]) + ")", e.type),
		Intrinsic.TextureSampleCompare => p.derivativeCall("textureSampleCompare", o),
		Intrinsic.TextureSampleCompareLevel => "textureSampleCompareLevel(" + p.args(o) + ")",
		Intrinsic.TextureSampleLevel => "textureSampleLevel(" + p.args(o) + ")",
		Intrinsic.TextureSampleBias => p.derivativeCall("textureSampleBias", o),
		Intrinsic.TextureSampleGrad => "textureSampleGrad(" + p.args(o) + ")",
		Intrinsic.WorkgroupBarrier => "workgroupBarrier()",
		Intrinsic.StorageBarrier => "storageBarrier()",
		Intrinsic.TextureBarrier => "textureBarrier()",
		Intrinsic.WorkgroupUniformLoad => "workgroupUniformLoad(&" + p.expr(o[0]) + ")",
		_ => isAtomic(op) ? p.atomicText(e) : p.fail(op.toString() + " has no WGSL spelling"),
	};
}

function ioName(this p: WgslPrinter, index: int32): string {
	const io = p.module.ios[index];
	if (io.stage != p.stage) {
		return p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
	}
	return p.ioNames[index];
}

function conditionalText(this p: WgslPrinter, e: ShaderExpr): string {
	const [condition, yes, no] = [e.operands[0], e.operands[1], e.operands[2]];
	if (e.type.kind != ShaderTypeKind.Scalar && e.type.kind != ShaderTypeKind.Vector) {
		return p.fail("a conditional of a " + e.type.kind.toString());
	}
	if (!isHoisted(e)) {
		return "select(" + p.expr(no) + ", " + p.expr(yes) + ", " + p.expr(condition) + ")";
	}
	if (p.unhoistable != "") {
		return p.fail("a conditional whose branch calls a function, " + p.unhoistable);
	}
	const test = p.expr(condition);
	const name = p.claim(p.scope, "selected");
	p.emit("var " + name + " : " + p.typeName(e.type) + ";");
	p.open("if (" + test + ")");
	p.emit(name + " = " + p.expr(yes) + ";");
	p.otherwise();
	p.emit(name + " = " + p.expr(no) + ";");
	p.close();
	return name;
}

function guardedBinary(this p: WgslPrinter, e: ShaderExpr): string {
	const shortCircuit = e.binary == BinaryOp.LogicalAnd || e.binary == BinaryOp.LogicalOr;
	if (shortCircuit && hoists(e.operands[1])) {
		return p.fail("a conditional whose branch calls a function, right of '" +
			binaryOperator(e.binary) + "'");
	}
	return p.binaryText(e);
}

export function expressionText(this p: WgslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	return match (e.kind) {
		ExprKind.Literal => p.literalText(e.type, e.value),
		ExprKind.Local | ExprKind.Param | ExprKind.Constant | ExprKind.Workgroup |
			ExprKind.Private => p.declaredName(e),
		ExprKind.Io => p.ioName(e.index),
		ExprKind.Resource => p.resourceNames[e.index],
		ExprKind.BlockMember => p.resourceNames[e.index] + "." +
			p.memberName(p.module.resources[e.index].type, e.member),
		ExprKind.Unary => p.unaryText(e),
		ExprKind.Binary => p.guardedBinary(e),
		ExprKind.Conditional => p.conditionalText(e),
		ExprKind.Call => p.functionNames[e.index] + "(" + p.args(o) + ")",
		ExprKind.Intrinsic => p.intrinsicText(e),
		ExprKind.Construct | ExprKind.Convert => p.typeName(e.type) + "(" + p.args(o) + ")",
		ExprKind.Field => p.expr(o[0]) + "." + p.memberName(o[0].type, e.index),
		ExprKind.Swizzle => p.expr(o[0]) + "." + swizzleText(e.components),
		ExprKind.Index => p.expr(o[0]) + "[" + p.expr(o[1]) + "]",
	};
}
