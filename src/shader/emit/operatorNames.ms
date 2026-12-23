import { AssignOp, BinaryOp } from "../ir";

export function binaryNamed(operator: string): BinaryOp | null {
	return match (operator) {
		"+" => BinaryOp.Add,
		"-" => BinaryOp.Sub,
		"*" => BinaryOp.Mul,
		"/" => BinaryOp.Div,
		"%" => BinaryOp.Mod,
		"&" => BinaryOp.BitAnd,
		"|" => BinaryOp.BitOr,
		"^" => BinaryOp.BitXor,
		"<<" => BinaryOp.ShiftLeft,
		">>" => BinaryOp.ShiftRight,
		"&&" => BinaryOp.LogicalAnd,
		"||" => BinaryOp.LogicalOr,
		"==" => BinaryOp.Equal,
		"!=" => BinaryOp.NotEqual,
		"<" => BinaryOp.Less,
		"<=" => BinaryOp.LessEqual,
		">" => BinaryOp.Greater,
		">=" => BinaryOp.GreaterEqual,
		_ => null,
	};
}

export function assignNamed(operator: string): AssignOp | null {
	return match (operator) {
		"=" => AssignOp.Set,
		"+=" => AssignOp.Add,
		"-=" => AssignOp.Sub,
		"*=" => AssignOp.Mul,
		"/=" => AssignOp.Div,
		"%=" => AssignOp.Mod,
		_ => null,
	};
}
