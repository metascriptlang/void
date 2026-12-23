import {
	BinaryOp,
	ExprKind,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	UnaryOp,
	vectorType,
} from "../ir";
import { hasCallOrEffect } from "../irWalk";
import { Op } from "./instructions";
import { Spirv, fail, fresh } from "./spirv";
import { typeId } from "./types";
import { branch, emit, label, typed } from "./code";
import { boolConstant, isNumeric, rowsOf, scalarConstant, shaped, splat } from "./constants";

export function unary(this p: Spirv, e: ShaderExpr): int32 {
	const t = e.type;
	const operand = e.operands[0];
	if (p.constantOwner != "" && e.unary == UnaryOp.Negate && operand.kind == ExprKind.Literal &&
		t.kind == ShaderTypeKind.Scalar && t.scalar != ScalarKind.Bool) {
		return p.scalarConstant(t.scalar, -operand.value);
	}
	const x = p.value(e.operands[0]);
	if (!isNumeric(t)) {
		return p.fail(e.unary.toString() + " of a " + t.kind.toString());
	}
	const type = p.typeId(t);
	return match (e.unary) {
		UnaryOp.Negate => t.scalar == ScalarKind.Bool ? p.fail("Negate of a bool") :
			p.typed(t.scalar == ScalarKind.F32 ? Op.FNegate : Op.SNegate, type, [x]),
		UnaryOp.Not => p.typed(t.scalar == ScalarKind.Bool ? Op.LogicalNot : Op.Not, type, [x]),
	};
}

function isComparison(op: BinaryOp): boolean {
	return op == BinaryOp.Equal || op == BinaryOp.NotEqual || op == BinaryOp.Less ||
		op == BinaryOp.LessEqual || op == BinaryOp.Greater || op == BinaryOp.GreaterEqual;
}

function isBitwise(op: BinaryOp): boolean {
	return op == BinaryOp.BitAnd || op == BinaryOp.BitOr || op == BinaryOp.BitXor ||
		op == BinaryOp.LogicalAnd || op == BinaryOp.LogicalOr;
}

function binaryOpcode(op: BinaryOp, s: ScalarKind): Op {
	const f = s == ScalarKind.F32;
	const i = s == ScalarKind.I32;
	const b = s == ScalarKind.Bool;
	return match (op) {
		BinaryOp.Add => f ? Op.FAdd : Op.IAdd,
		BinaryOp.Sub => f ? Op.FSub : Op.ISub,
		BinaryOp.Mul => f ? Op.FMul : Op.IMul,
		BinaryOp.Div => f ? Op.FDiv : i ? Op.SDiv : Op.UDiv,
		BinaryOp.Mod => f ? Op.FRem : Op.UMod,
		BinaryOp.BitAnd => b ? Op.LogicalAnd : Op.BitwiseAnd,
		BinaryOp.BitOr => b ? Op.LogicalOr : Op.BitwiseOr,
		BinaryOp.BitXor => b ? Op.LogicalNotEqual : Op.BitwiseXor,
		BinaryOp.ShiftLeft => Op.ShiftLeftLogical,
		BinaryOp.ShiftRight => i ? Op.ShiftRightArithmetic : Op.ShiftRightLogical,
		BinaryOp.LogicalAnd => Op.LogicalAnd,
		BinaryOp.LogicalOr => Op.LogicalOr,
		BinaryOp.Equal => b ? Op.LogicalEqual : f ? Op.FOrdEqual : Op.IEqual,
		BinaryOp.NotEqual => b ? Op.LogicalNotEqual : f ? Op.FOrdNotEqual : Op.INotEqual,
		BinaryOp.Less => f ? Op.FOrdLessThan : i ? Op.SLessThan : Op.ULessThan,
		BinaryOp.LessEqual => f ? Op.FOrdLessThanEqual : i ? Op.SLessThanEqual :
			Op.ULessThanEqual,
		BinaryOp.Greater => f ? Op.FOrdGreaterThan : i ? Op.SGreaterThan : Op.UGreaterThan,
		BinaryOp.GreaterEqual => f ? Op.FOrdGreaterThanEqual : i ? Op.SGreaterThanEqual :
			Op.UGreaterThanEqual,
	};
}

function columnwise(this p: Spirv, op: BinaryOp, t: ShaderType, l: int32, r: int32): int32 {
	const column = p.typeId(vectorType(ScalarKind.F32, t.rows));
	let columns: int32[] = [];
	for (let c: int32 = 0; c < t.columns; c++) {
		const x = p.typed(Op.CompositeExtract, column, [l, c]);
		const y = p.typed(Op.CompositeExtract, column, [r, c]);
		columns.push(p.typed(op == BinaryOp.Add ? Op.FAdd : Op.FSub, column, [x, y]));
	}
	return p.typed(Op.CompositeConstruct, p.typeId(t), columns);
}

function matrixProduct(left: ShaderTypeKind, right: ShaderTypeKind): Op | null {
	if (left == ShaderTypeKind.Matrix) {
		return match (right) {
			ShaderTypeKind.Matrix => Op.MatrixTimesMatrix,
			ShaderTypeKind.Vector => Op.MatrixTimesVector,
			ShaderTypeKind.Scalar => Op.MatrixTimesScalar,
			_ => null,
		};
	}
	if (right != ShaderTypeKind.Matrix) { return null; }
	return match (left) {
		ShaderTypeKind.Vector => Op.VectorTimesMatrix,
		ShaderTypeKind.Scalar => Op.MatrixTimesScalar,
		_ => null,
	};
}

function comparison(
	this p: Spirv,
	op: BinaryOp,
	t: ShaderType,
	s: ScalarKind,
	rows: int32,
	a: int32,
	b: int32,
): int32 {
	const equality = op == BinaryOp.Equal || op == BinaryOp.NotEqual;
	if (s == ScalarKind.Bool && !equality) { return p.fail(op.toString() + " of bools"); }
	const compared = p.typed(binaryOpcode(op, s), p.typeId(shaped(ScalarKind.Bool, rows)), [a, b]);
	if (t.kind == ShaderTypeKind.Vector || rows == 1) { return compared; }
	if (!equality) { return p.fail(op.toString() + " of vectors into one bool"); }
	return p.typed(op == BinaryOp.Equal ? Op.All : Op.Any, p.typeId(t), [compared]);
}

function spread(this p: Spirv, t: ShaderType, x: int32, rows: int32): int32 {
	return t.kind == ShaderTypeKind.Scalar && rows > 1 ?
		p.splat(vectorType(t.scalar, rows), x) : x;
}

export function arithmetic(
	this p: Spirv,
	op: BinaryOp,
	t: ShaderType,
	lt: ShaderType,
	l: int32,
	rt: ShaderType,
	r: int32,
): int32 {
	const type = p.typeId(t);
	const product = op == BinaryOp.Mul ? matrixProduct(lt.kind, rt.kind) : null;
	if (product !== null) {
		return p.typed(product, type, lt.kind == ShaderTypeKind.Scalar ? [r, l] : [l, r]);
	}
	if ((op == BinaryOp.Add || op == BinaryOp.Sub) && lt.kind == ShaderTypeKind.Matrix &&
		rt.kind == ShaderTypeKind.Matrix) {
		return p.columnwise(op, t, l, r);
	}
	if (!isNumeric(lt) || !isNumeric(rt)) {
		return p.fail(op.toString() + " of a " + (isNumeric(lt) ? rt : lt).kind.toString());
	}
	const s = lt.scalar;
	if (op == BinaryOp.Mul && s == ScalarKind.F32 && lt.kind != rt.kind) {
		return p.typed(Op.VectorTimesScalar, type,
			lt.kind == ShaderTypeKind.Vector ? [l, r] : [r, l]);
	}
	const rows = lt.kind == ShaderTypeKind.Vector ? lt.rows : rowsOf(rt);
	const a = p.spread(lt, l, rows);
	const b = p.spread(rt, r, rows);
	if (isComparison(op)) { return p.comparison(op, t, s, rows, a, b); }
	if (s == ScalarKind.Bool && !isBitwise(op)) { return p.fail(op.toString() + " of bools"); }
	if (op == BinaryOp.Mod && s == ScalarKind.I32) {
		const quotient = p.typed(Op.SDiv, type, [a, b]);
		const product = p.typed(Op.IMul, type, [quotient, b]);
		return p.typed(Op.ISub, type, [a, product]);
	}
	return p.typed(binaryOpcode(op, s), type, [a, b]);
}

export function binary(this p: Spirv, e: ShaderExpr): int32 {
	if (e.binary == BinaryOp.LogicalAnd || e.binary == BinaryOp.LogicalOr) {
		return p.shortCircuit(e);
	}
	return p.twoSided(e, e.binary);
}

export function twoSided(this p: Spirv, e: ShaderExpr, op: BinaryOp): int32 {
	const [a, b] = [e.operands[0], e.operands[1]];
	const l = p.value(a);
	const r = p.value(b);
	return p.arithmetic(op, e.type, a.type, l, b.type, r);
}

function shortCircuit(this p: Spirv, e: ShaderExpr): int32 {
	const and = e.binary == BinaryOp.LogicalAnd;
	const type = p.typeId(e.type);
	const l = p.value(e.operands[0]);
	if (!hasCallOrEffect(e.operands[1])) {
		const r = p.value(e.operands[1]);
		return p.typed(and ? Op.LogicalAnd : Op.LogicalOr, type, [l, r]);
	}
	const from = p.block;
	const right = p.fresh();
	const merge = p.fresh();
	p.emit(Op.SelectionMerge, [merge, 0]);
	p.emit(Op.BranchConditional, and ? [l, right, merge] : [l, merge, right]);
	p.label(right);
	const r = p.value(e.operands[1]);
	const fromRight = p.block;
	p.branch(merge);
	p.label(merge);
	return p.typed(Op.Phi, type, [p.boolConstant(!and), from, r, fromRight]);
}

function conditionFor(this p: Spirv, t: ShaderType, conditionType: ShaderType, c: int32): int32 {
	if (t.kind == ShaderTypeKind.Vector && conditionType.kind == ShaderTypeKind.Scalar) {
		return p.splat(vectorType(ScalarKind.Bool, t.rows), c);
	}
	return c;
}

export function conditional(this p: Spirv, e: ShaderExpr): int32 {
	const o = e.operands;
	const t = e.type;
	const type = p.typeId(t);
	const c = p.value(o[0]);
	if (isNumeric(t) && !hasCallOrEffect(o[1]) && !hasCallOrEffect(o[2])) {
		const yes = p.value(o[1]);
		const no = p.value(o[2]);
		return p.typed(Op.Select, type, [p.conditionFor(t, o[0].type, c), yes, no]);
	}
	const yesLabel = p.fresh();
	const noLabel = p.fresh();
	const merge = p.fresh();
	p.emit(Op.SelectionMerge, [merge, 0]);
	p.emit(Op.BranchConditional, [c, yesLabel, noLabel]);
	p.label(yesLabel);
	const yes = p.value(o[1]);
	const fromYes = p.block;
	p.branch(merge);
	p.label(noLabel);
	const no = p.value(o[2]);
	const fromNo = p.block;
	p.branch(merge);
	p.label(merge);
	return p.typed(Op.Phi, type, [yes, fromYes, no, fromNo]);
}

export function converted(this p: Spirv, from: ShaderType, t: ShaderType, x: int32): int32 {
	if (!isNumeric(t) || from.kind != t.kind || rowsOf(from) != rowsOf(t)) {
		return p.fail("a conversion from a " + from.kind.toString() + " to a " +
			t.kind.toString());
	}
	const s = from.scalar;
	const d = t.scalar;
	const type = p.typeId(t);
	if (s == d) { return x; }
	if (d == ScalarKind.Bool) {
		const zero = p.splat(from, p.scalarConstant(s, 0.0));
		return p.typed(s == ScalarKind.F32 ? Op.FUnordNotEqual : Op.INotEqual, type,
			[x, zero]);
	}
	if (s == ScalarKind.Bool) {
		const one = p.splat(t, p.scalarConstant(d, 1.0));
		const zero = p.splat(t, p.scalarConstant(d, 0.0));
		return p.typed(Op.Select, type, [x, one, zero]);
	}
	if (s == ScalarKind.F32) {
		return p.typed(d == ScalarKind.I32 ? Op.ConvertFToS : Op.ConvertFToU, type, [x]);
	}
	if (d == ScalarKind.F32) {
		return p.typed(s == ScalarKind.I32 ? Op.ConvertSToF : Op.ConvertUToF, type, [x]);
	}
	return p.typed(Op.Bitcast, type, [x]);
}

export function selected(this p: Spirv, e: ShaderExpr): int32 {
	const o = e.operands;
	const t = e.type;
	if (!isNumeric(t)) {
		return p.fail("a Select of a " + t.kind.toString());
	}
	const no = p.value(o[0]);
	const yes = p.value(o[1]);
	const c = p.value(o[2]);
	return p.typed(Op.Select, p.typeId(t), [p.conditionFor(t, o[2].type, c), yes, no]);
}
