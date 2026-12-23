import {
	BinaryOp,
	Builtin,
	ExprKind,
	Intrinsic,
	IoDirection,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	isAtomic,
	sameShaderType,
} from "../ir";
import { storageElementLayout } from "../layout";
import { hasCallOrEffect } from "../irWalk";
import {
	exchangeSlot,
	floatText,
	isComponentCompare,
	isIntMin,
	isMath,
	pointed,
	repeatedBitsOperand,
	splitHelperName,
} from "../spelling";
import { isScalarKind, isSquareMatrix, swizzleText } from "../print/shaderPrinter";
import { builtinName } from "./reservedWords";
import { exchangeSuffix } from "./helpers";
import { MslPrinter, THREADGROUP_BARRIER } from "./mslPrinter";
import {
	compareText,
	countText,
	dimensionsText,
	loadText,
	sampleText,
	storeText,
} from "./textures";
import { threadedArgs } from "./threads";

function numberText(value: float64): string {
	const text = pointed(floatText(value));
	return text.startsWith("-") ? "(" + text + ")" : text;
}

function scalarLiteral(s: ScalarKind, value: float64): string {
	if (s == ScalarKind.Bool) { return value != 0.0 ? "true" : "false"; }
	if (s == ScalarKind.F32) { return numberText(value); }
	if (isIntMin(s, value)) { return "(-2147483647 - 1)"; }
	const text = String(value as int64) + (s == ScalarKind.U32 ? "u" : "");
	return value < 0.0 ? "(" + text + ")" : text;
}

function literalText(this p: MslPrinter, t: ShaderType, value: float64): string {
	return match (t.kind) {
		ShaderTypeKind.Scalar => scalarLiteral(t.scalar, value),
		ShaderTypeKind.Vector => p.typeName(t) + "(" + scalarLiteral(t.scalar, value) + ")",
		_ => p.fail("a literal of a " + t.kind.toString()),
	};
}

function splitCall(this p: MslPrinter, e: ShaderExpr): string {
	p.usedSplit(e.type);
	return splitHelperName(e.type) + "(" + p.expr(e.operands[0]) + ")";
}

function atomicText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const place = "&" + p.expr(o[0]);
	const rest = o.slice(1).map((a) => ", " + p.expr(a)).join("");
	if (e.intrinsic == Intrinsic.AtomicCompareExchangeWeak) {
		const slot = exchangeSlot(o[0].type.scalar);
		p.exchanges[slot] = true;
		return "atomicCompareExchangeWeak" + exchangeSuffix(slot) + "(" + place + rest + ")";
	}
	const name = match (e.intrinsic) {
		Intrinsic.AtomicLoad => "atomic_load_explicit",
		Intrinsic.AtomicStore => "atomic_store_explicit",
		Intrinsic.AtomicAdd => "atomic_fetch_add_explicit",
		Intrinsic.AtomicSub => "atomic_fetch_sub_explicit",
		Intrinsic.AtomicMax => "atomic_fetch_max_explicit",
		Intrinsic.AtomicMin => "atomic_fetch_min_explicit",
		Intrinsic.AtomicAnd => "atomic_fetch_and_explicit",
		Intrinsic.AtomicOr => "atomic_fetch_or_explicit",
		Intrinsic.AtomicXor => "atomic_fetch_xor_explicit",
		Intrinsic.AtomicExchange => "atomic_exchange_explicit",
		_ => p.fail(e.intrinsic.toString() + " has no MSL atomic spelling"),
	};
	return name + "(" + place + rest + ", memory_order_relaxed)";
}

function lengthText(this p: MslPrinter, e: ShaderExpr): string {
	const index = e.operands[0].index;
	const element = storageElementLayout(p.module, index);
	if (!element.ok) { return p.fail(element.error); }
	const count = "(" + p.lengths + "[" + String(p.slots[index]) + "] / " +
		String(element.value.size) + "u)";
	return e.type.scalar == ScalarKind.I32 ? "int" + count : count;
}

function signText(this p: MslPrinter, e: ShaderExpr): string {
	const x = e.operands[0];
	if (isScalarKind(x.type, ScalarKind.F32)) { return "sign(" + p.expr(x) + ")"; }
	if (hasCallOrEffect(x)) { return p.fail("Sign of an integer whose operand calls a function"); }
	const zero = p.literalText(x.type, 0.0);
	const resultText = p.typeName(e.type);
	const operand = p.expr(x);
	return "(" + resultText + "(" + operand + " > " + zero + ") - " + resultText + "(" + operand +
		" < " + zero + "))";
}

function selectText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const condition = p.expr(o[2]);
	const splat = o[2].type.kind == ShaderTypeKind.Scalar && e.type.kind == ShaderTypeKind.Vector;
	return "select(" + p.expr(o[0]) + ", " + p.expr(o[1]) + ", " +
		(splat ? "bool" + String(e.type.rows) + "(" + condition + ")" : condition) + ")";
}

function leadingBitText(this p: MslPrinter, e: ShaderExpr): string {
	const x = p.expr(e.operands[0]);
	const none = p.typeName(e.type) + "(-1)";
	return e.type.scalar == ScalarKind.I32 ?
		"select(31 - clz(select(" + x + ", ~" + x + ", " + x + " < 0)), " + none + ", " + x +
			" == 0 || " + x + " == -1)" :
		"select(31 - clz(" + x + "), " + none + ", " + x + " == 0)";
}

function bitRange(this p: MslPrinter, offset: ShaderExpr, count: ShaderExpr): string {
	const from = p.expr(offset);
	return "min(" + from + ", 32u), min(" + p.expr(count) + ", 32u - min(" + from + ", 32u))";
}

// The compound spellings: ctz and clz count the full width, where
// WGSL answers -1 for no bit, and extract_bits and insert_bits are undefined past the 32 bits
// WGSL clamps to. An operand printed more than once must not call a function.
function bitsText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const op = e.intrinsic;
	const repeated = op == Intrinsic.FirstLeadingBit ? 0 : repeatedBitsOperand(op);
	if (repeated >= 0 && hasCallOrEffect(o[repeated])) {
		return p.fail(op.toString() +
			" prints an operand more than once, and it calls a function");
	}
	return match (op) {
		Intrinsic.FirstTrailingBit => "(((ctz(" + p.expr(o[0]) + ") + 1) % 33) - 1)",
		Intrinsic.FirstLeadingBit => p.leadingBitText(e),
		Intrinsic.Pack2x16Float => "as_type<uint>(half2(" + p.expr(o[0]) + "))",
		Intrinsic.Unpack2x16Float => "float2(as_type<half2>(" + p.expr(o[0]) + "))",
		Intrinsic.ExtractBits =>
			"extract_bits(" + p.expr(o[0]) + ", " + p.bitRange(o[1], o[2]) + ")",
		Intrinsic.InsertBits => "insert_bits(" + p.expr(o[0]) + ", " + p.expr(o[1]) + ", " +
			p.bitRange(o[2], o[3]) + ")",
		_ => p.fail(op.toString() + " is no compound bit spelling"),
	};
}

function intrinsicText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const op = e.intrinsic;
	if (op == Intrinsic.Bitcast) {
		return "as_type<" + p.typeName(e.type) + ">(" + p.expr(o[0]) + ")";
	}
	const name = isMath(op) ? builtinName(op) : "";
	if (name != "") { return name + "(" + p.args(o) + ")"; }
	if (isComponentCompare(op)) { return p.componentCompareText(e); }
	return match (op) {
		Intrinsic.FirstLeadingBit | Intrinsic.FirstTrailingBit | Intrinsic.ExtractBits |
			Intrinsic.InsertBits | Intrinsic.Pack2x16Float | Intrinsic.Unpack2x16Float =>
			p.bitsText(e),
		Intrinsic.Sign => p.signText(e),
		Intrinsic.Modf | Intrinsic.Frexp => p.splitCall(e),
		Intrinsic.Degrees => "(" + p.expr(o[0]) + " * 57.295779513082323)",
		Intrinsic.Radians => "(" + p.expr(o[0]) + " * 0.017453292519943295)",
		Intrinsic.Inverse => isSquareMatrix(e.type) ? p.inverseCall(e) :
			p.fail("Inverse of a " + e.type.kind.toString() + " that is no square matrix"),
		Intrinsic.UpperLeft3x3 => p.upperLeftCall(e),
		Intrinsic.Select => p.selectText(e),
		Intrinsic.TextureLoad => p.loadText(e),
		Intrinsic.TextureStore => p.storeText(e),
		Intrinsic.TextureDimensions => p.dimensionsText(e),
		Intrinsic.TextureNumSamples => p.countText(e, "get_num_samples"),
		Intrinsic.TextureNumLevels => p.countText(e, "get_num_mip_levels"),
		Intrinsic.TextureNumLayers => p.countText(e, "get_array_size"),
		Intrinsic.TextureSampleCompare => p.compareText(e, false),
		Intrinsic.TextureSampleCompareLevel => p.compareText(e, true),
		Intrinsic.TextureSample | Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias |
			Intrinsic.TextureSampleGrad => p.sampleText(e),
		Intrinsic.WorkgroupBarrier => THREADGROUP_BARRIER,
		Intrinsic.StorageBarrier => "threadgroup_barrier(mem_flags::mem_device)",
		Intrinsic.TextureBarrier => "threadgroup_barrier(mem_flags::mem_texture)",
		Intrinsic.WorkgroupUniformLoad => p.expr(o[0]),
		Intrinsic.ArrayLength => p.lengthText(e),
		_ => isAtomic(op) ? p.atomicText(e) : p.fail(op.toString() + " has no MSL spelling"),
	};
}

function constructText(this p: MslPrinter, e: ShaderExpr): string {
	const t = e.type;
	if (t.kind == ShaderTypeKind.Array) {
		return p.fail("an array value outside a local's or constant's initializer");
	}
	if (t.kind == ShaderTypeKind.Struct) {
		return p.structNames[t.structIndex] + "{" + p.args(e.operands) + "}";
	}
	const scalars = t.kind == ShaderTypeKind.Matrix && e.operands.length == t.columns * t.rows;
	if (!scalars) { return p.typeName(t) + "(" + p.args(e.operands) + ")"; }
	let columns: string[] = [];
	for (let c = 0; c < t.columns; c++) {
		const column = e.operands.slice(c * t.rows, (c + 1) * t.rows);
		columns.push("float" + String(t.rows) + "(" + p.args(column) + ")");
	}
	return p.typeName(t) + "(" + columns.join(", ") + ")";
}

function isPackedMember(this p: MslPrinter, t: ShaderType, member: int32): boolean {
	return t.kind == ShaderTypeKind.Struct && p.packed[t.structIndex][member];
}

export function placeText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	return match (e.kind) {
		ExprKind.BlockMember => p.resourceNames[e.index] + "." +
			p.memberName(p.module.resources[e.index].type, e.member),
		ExprKind.Field => p.placeText(o[0]) + "." + p.memberName(o[0].type, e.index),
		ExprKind.Swizzle => p.placeText(o[0]) + "." + swizzleText(e.components),
		ExprKind.Index => p.placeText(o[0]) + "[" + p.expr(o[1]) + "]",
		_ => p.expr(e),
	};
}

function ioText(this p: MslPrinter, index: int32): string {
	const io = p.module.ios[index];
	if (io.stage != p.stage) {
		return p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
	}
	if (io.builtin != Builtin.None && io.direction == IoDirection.In) { return p.ioNames[index]; }
	return (io.direction == IoDirection.In ? "in." : "out.") + p.ioNames[index];
}

function callOf(this p: MslPrinter, e: ShaderExpr): string {
	const args = e.operands.map((a) => p.expr(a)).concat(p.threadedArgs(e.index));
	return p.functionNames[e.index] + "(" + args.join(", ") + ")";
}

export function expressionText(this p: MslPrinter, e: ShaderExpr): string {
	const m = p.module;
	const o = e.operands;
	if (e.type.kind == ShaderTypeKind.Array &&
		(e.kind == ExprKind.Conditional || e.kind == ExprKind.Call)) {
		return p.fail("an array value outside a local's or constant's initializer");
	}
	return match (e.kind) {
		ExprKind.Literal => p.literalText(e.type, e.value),
		ExprKind.Local | ExprKind.Param | ExprKind.Constant | ExprKind.Workgroup =>
			p.declaredName(e),
		ExprKind.Io => p.ioText(e.index),
		ExprKind.Resource => p.resourceNames[e.index],
		ExprKind.Private => p.fail("private variable '" + m.privates[e.index].name +
			"' has no MSL form yet"),
		ExprKind.BlockMember => p.isPackedMember(m.resources[e.index].type, e.member) ?
			p.typeName(e.type) + "(" + p.placeText(e) + ")" : p.placeText(e),
		ExprKind.Unary => p.unaryText(e),
		ExprKind.Binary => e.binary == BinaryOp.Mod && isScalarKind(e.type, ScalarKind.F32) ?
			"fmod(" + p.args(o) + ")" : p.binaryText(e),
		ExprKind.Conditional => "(" + p.expr(o[0]) + " ? " + p.expr(o[1]) + " : " +
			p.expr(o[2]) + ")",
		ExprKind.Call => p.callOf(e),
		ExprKind.Intrinsic => p.intrinsicText(e),
		ExprKind.Construct => p.constructText(e),
		ExprKind.Convert => e.type.kind == ShaderTypeKind.Matrix &&
			!sameShaderType(e.type, o[0].type) ? p.fail("Convert between matrix sizes") :
			p.typeName(e.type) + "(" + p.expr(o[0]) + ")",
		ExprKind.Field => p.isPackedMember(o[0].type, e.index) ?
			p.typeName(e.type) + "(" + p.placeText(e) + ")" :
			p.expr(o[0]) + "." + p.memberName(o[0].type, e.index),
		ExprKind.Swizzle => p.expr(o[0]) + "." + swizzleText(e.components),
		ExprKind.Index => p.expr(o[0]) + "[" + p.expr(o[1]) + "]",
	};
}
