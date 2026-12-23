import { ScalarKind, ShaderType, ShaderTypeKind, scalarType, vectorType } from "./shaderType";
import { Intrinsic, isEffect } from "./intrinsic";

export enum ExprKind {
	Literal,
	Local,
	Param,
	Constant,
	Io,
	Resource,
	BlockMember,
	Unary,
	Binary,
	Conditional,
	Call,
	Intrinsic,
	Construct,
	Convert,
	Field,
	Swizzle,
	Index,
	Workgroup,
	Private,
}

export enum UnaryOp {
	Negate,
	Not,
}

export enum BinaryOp {
	Add,
	Sub,
	Mul,
	Div,
	Mod,
	BitAnd,
	BitOr,
	BitXor,
	ShiftLeft,
	ShiftRight,
	LogicalAnd,
	LogicalOr,
	Equal,
	NotEqual,
	Less,
	LessEqual,
	Greater,
	GreaterEqual,
}

export function isShift(op: BinaryOp): boolean {
	return op == BinaryOp.ShiftLeft || op == BinaryOp.ShiftRight;
}

export function hasCallOrEffect(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Call || e.kind == ExprKind.Intrinsic && isEffect(e.intrinsic) ||
		e.operands.some((o) => hasCallOrEffect(o));
}

export function isUniformLoad(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.WorkgroupUniformLoad;
}

export class ShaderExpr {
	kind: ExprKind = ExprKind.Literal;
	type: ShaderType = new ShaderType();
	value: float64 = 0.0;
	index: int32 = -1;
	member: int32 = -1;
	unary: UnaryOp = UnaryOp.Negate;
	binary: BinaryOp = BinaryOp.Add;
	intrinsic: Intrinsic = Intrinsic.Abs;
	components: int32[] = [];
	rgba: boolean = false;
	operands: ShaderExpr[] = [];
}

export function exprOf(kind: ExprKind, type: ShaderType, index: int32,
	operands: ShaderExpr[]): ShaderExpr {
	let e = new ShaderExpr();
	e.kind = kind;
	e.type = type;
	e.index = index;
	e.operands = operands;
	return e;
}

export function literal(type: ShaderType, value: float64): ShaderExpr {
	let e = exprOf(ExprKind.Literal, type, -1, []);
	e.value = value;
	return e;
}

export function binaryOf(op: BinaryOp, type: ShaderType, left: ShaderExpr,
	right: ShaderExpr): ShaderExpr {
	let e = exprOf(ExprKind.Binary, type, -1, [left, right]);
	e.binary = op;
	return e;
}

export function intrinsicOf(op: Intrinsic, type: ShaderType, args: ShaderExpr[]): ShaderExpr {
	let e = exprOf(ExprKind.Intrinsic, type, -1, args);
	e.intrinsic = op;
	return e;
}

export function maskedShiftAmount(amount: ShaderExpr): ShaderExpr {
	const mask = exprOf(ExprKind.Construct, amount.type, -1,
		[literal(scalarType(ScalarKind.U32), 31.0)]);
	return binaryOf(BinaryOp.BitAnd, amount.type, amount,
		amount.type.kind == ShaderTypeKind.Scalar ? mask.operands[0] : mask);
}

export function saturatingToInt(x: ShaderExpr, to: ScalarKind): ShaderExpr {
	const signed = to == ScalarKind.I32;
	const f32 = x.type;
	const vector = f32.kind == ShaderTypeKind.Vector;
	const splat = (v: float64) => vector ?
		exprOf(ExprKind.Construct, f32, -1, [literal(scalarType(ScalarKind.F32), v)]) :
		literal(f32, v);
	const bounded = intrinsicOf(Intrinsic.Clamp, f32, [x, splat(signed ? -2147483648.0 : 0.0),
		splat(signed ? 2147483520.0 : 4294967040.0)]);
	return exprOf(ExprKind.Convert, vector ? vectorType(to, f32.rows) : scalarType(to), -1,
		[bounded]);
}

export function definedUnsignedDivisor(divisor: ShaderExpr): ShaderExpr {
	return intrinsicOf(Intrinsic.Max, divisor.type, [divisor, literal(divisor.type, 1.0)]);
}

export function zeroOf(t: ShaderType): ShaderExpr {
	if (t.kind == ShaderTypeKind.Scalar) { return literal(t, 0.0); }
	return exprOf(ExprKind.Construct, t, -1, [literal(scalarType(t.scalar), 0.0)]);
}

export function rootOf(e: ShaderExpr): ShaderExpr {
	const through = e.kind == ExprKind.Field || e.kind == ExprKind.Swizzle ||
		e.kind == ExprKind.Index;
	return through && e.operands.length > 0 ? rootOf(e.operands[0]) : e;
}
