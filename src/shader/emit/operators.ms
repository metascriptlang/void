import { BinaryExprData, Node, TypeKind, getType } from "std/meta";
import {
	BinaryOp,
	ExprKind,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	binaryOf,
	definedUnsignedDivisor,
	exprOf,
	isShift,
	literal,
	maskedShiftAmount,
	saturatingToInt,
	scalarType,
	vectorType,
} from "../ir";
import { constantExpr, zeroComponent } from "./constantFold";
import { Lowering } from "./lowering";
import { binaryNamed } from "./operatorNames";
import { fail } from "./refusal";
import { isInteger, kindOf, looseType } from "./valueTypes";

export function isIntegerScalar(n: Node): boolean {
	return match (kindOf(n)) {
		TypeKind.Int32 | TypeKind.Uint32 => true,
		_ => false,
	};
}

function isScalar(n: Node): boolean {
	return match (kindOf(n)) {
		TypeKind.Float32 | TypeKind.Int32 | TypeKind.Uint32 | TypeKind.Boolean => true,
		_ => false,
	};
}

export function unsignedOperands(n: Node): boolean {
	const both = n as BinaryExprData;
	return kindOf(both.left) == TypeKind.Uint32 && kindOf(both.right) == TypeKind.Uint32;
}

export @comptime function checkedOperator(this l: Lowering, n: Node): BinaryOp {
	const both = n as BinaryExprData;
	const op = both.operator == "===" ? "==" : both.operator == "!==" ? "!=" : both.operator;
	const operator = binaryNamed(op);
	if (operator == null) { fail(n, "operator '" + op + "' has no GLSL form yet"); }
	match (op) {
		"&&" | "||" => {
			if (kindOf(both.left) != TypeKind.Boolean || kindOf(both.right) != TypeKind.Boolean) {
				fail(n, "'" + op + "' takes booleans in a shader");
			}
		},
		"<" | "<=" | ">" | ">=" | "==" | "!=" => {
			if (!isScalar(both.left)) { fail(n, "'" + op + "' compares scalars in a shader"); }
		},
		"%" => {
			if (isIntegerScalar(both.left) && !unsignedOperands(n)) {
				fail(n, "'%' has a GLSL form for uint32 operands only: GLSL leaves a " +
					"negative int32 operand undefined");
			}
		},
		"/" => {
			if (isIntegerScalar(both.left) && !unsignedOperands(n)) {
				fail(n, "'/' has no GLSL form: GLSL does not truncate as MetaScript does");
			}
		},
		"&" | "|" | "^" | "<<" | ">>" => {
			if (!isInteger(l.looseType(getType(both.left)))) {
				fail(n, "'" + op + "' takes integers in a shader");
			}
		},
		_ => {},
	}
	return operator;
}

function shiftAmount(e: ShaderExpr): ShaderExpr {
	if (e.kind == ExprKind.Literal) {
		return literal(scalarType(ScalarKind.U32), ((e.value as int64) & 31) as float64);
	}
	if (e.type.scalar == ScalarKind.U32) { return maskedShiftAmount(e); }
	const type = e.type.kind == ShaderTypeKind.Vector ?
		vectorType(ScalarKind.U32, e.type.rows) : scalarType(ScalarKind.U32);
	return maskedShiftAmount(exprOf(ExprKind.Convert, type, -1, [e]));
}

@comptime function checkedDivisor(
	this l: Lowering,
	n: Node,
	operator: BinaryOp,
	type: ShaderType,
	left: ShaderExpr,
	right: ShaderExpr,
): ShaderExpr {
	if (type.scalar != ScalarKind.I32 && type.scalar != ScalarKind.U32) { return right; }
	const known = l.constantExpr(right);
	const zero = known && l.zeroComponent(right);
	if (zero && l.constantExpr(left)) {
		fail(n, (operator == BinaryOp.Div ? "'/' by a constant zero: an integer division" :
			"'%' by a constant zero: an integer remainder") +
			" of const-expressions by zero is a shader-creation error in WGSL");
	}
	return type.scalar == ScalarKind.U32 && (!known || zero) ? definedUnsignedDivisor(right) :
		right;
}

export @comptime function operation(
	this l: Lowering,
	n: Node,
	operator: BinaryOp,
	left: ShaderExpr,
	right: ShaderExpr,
): ShaderExpr {
	const type = l.looseType(getType(n));
	if (isShift(operator)) { return binaryOf(operator, type, left, shiftAmount(right)); }
	const divides = operator == BinaryOp.Div || operator == BinaryOp.Mod;
	return binaryOf(operator, type, left,
		divides ? l.checkedDivisor(n, operator, type, left, right) : right);
}

// Under a cast the checker gives a conditional the cast's type and leaves its arms their own:
// `(a ? x : y) as int32` over two float32.
export function armOf(arm: ShaderExpr, type: ShaderType): ShaderExpr {
	if (arm.type.kind != ShaderTypeKind.Scalar || type.kind != ShaderTypeKind.Scalar ||
		arm.type.scalar == type.scalar) {
		return arm;
	}
	return arm.type.scalar == ScalarKind.F32 && arm.kind != ExprKind.Literal ?
		saturatingToInt(arm, type.scalar) : exprOf(ExprKind.Convert, type, -1, [arm]);
}
