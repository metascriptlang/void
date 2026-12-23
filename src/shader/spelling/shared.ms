import { BinaryOp, ScalarKind, ShaderType, ShaderTypeKind } from "../ir";

export function binaryOperator(op: BinaryOp): string {
	return match (op) {
		BinaryOp.Add => "+",
		BinaryOp.Sub => "-",
		BinaryOp.Mul => "*",
		BinaryOp.Div => "/",
		BinaryOp.Mod => "%",
		BinaryOp.BitAnd => "&",
		BinaryOp.BitOr => "|",
		BinaryOp.BitXor => "^",
		BinaryOp.ShiftLeft => "<<",
		BinaryOp.ShiftRight => ">>",
		BinaryOp.LogicalAnd => "&&",
		BinaryOp.LogicalOr => "||",
		BinaryOp.Equal => "==",
		BinaryOp.NotEqual => "!=",
		BinaryOp.Less => "<",
		BinaryOp.LessEqual => "<=",
		BinaryOp.Greater => ">",
		BinaryOp.GreaterEqual => ">=",
	};
}

export function scalarName(s: ScalarKind): string {
	return match (s) {
		ScalarKind.F32 => "float",
		ScalarKind.I32 => "int",
		ScalarKind.U32 => "uint",
		ScalarKind.Bool => "bool",
	};
}

export function vectorPrefix(s: ScalarKind): string {
	return match (s) {
		ScalarKind.F32 => "",
		ScalarKind.I32 => "i",
		ScalarKind.U32 => "u",
		ScalarKind.Bool => "b",
	};
}

export function floatText(v: float64): string {
	return v == 0.0 && 1.0 / v < 0.0 ? "-0.0" : String(v);
}

export function pointed(text: string): string {
	return text.includes(".") || text.includes("e") ? text : text + ".0";
}

export function isIntMin(s: ScalarKind, v: float64): boolean {
	return s == ScalarKind.I32 && v == -2147483648.0;
}

// The structs of modf and frexp are predeclared in WGSL; the other targets declare one per width
// the module uses, with a helper that makes it.
export function splitStructName(t: ShaderType): string {
	const head = t.kind == ShaderTypeKind.ModfResult ? "ModfResult" : "FrexpResult";
	return head + (t.rows == 1 ? "F32" : "Vec" + String(t.rows) + "f");
}

export function splitHelperName(t: ShaderType): string {
	const head = t.kind == ShaderTypeKind.ModfResult ? "modf" : "frexp";
	return head + (t.rows == 1 ? "F32" : "Vec" + String(t.rows) + "f");
}

export function splitMember(t: ShaderType, member: int32): string {
	if (member == 0) { return "fract"; }
	return t.kind == ShaderTypeKind.ModfResult ? "whole" : "exp";
}
