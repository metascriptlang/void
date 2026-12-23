import { FeatureCondition } from "./condition";
import { ShaderExpr } from "./expression";

export enum StmtKind {
	Block,
	Let,
	Assign,
	Call,
	If,
	FeatureIf,
	While,
	For,
	Switch,
	Break,
	Continue,
	Return,
	Discard,
}

export enum AssignOp {
	Set,
	Add,
	Sub,
	Mul,
	Div,
	Mod,
	Increment,
	Decrement,
}

export class ShaderCase {
	labels: ShaderExpr[] = [];
	isDefault: boolean = false;
	body: ShaderStmt[] = [];
}

export class ShaderStmt {
	kind: StmtKind = StmtKind.Block;
	local: int32 = -1;
	assign: AssignOp = AssignOp.Set;
	target: ShaderExpr = new ShaderExpr();
	expr: ShaderExpr = new ShaderExpr();
	condition: FeatureCondition = new FeatureCondition();
	init: ShaderStmt[] = [];
	update: ShaderStmt[] = [];
	body: ShaderStmt[] = [];
	otherwise: ShaderStmt[] = [];
	cases: ShaderCase[] = [];
}

export function stmtOf(kind: StmtKind, expr: ShaderExpr, body: ShaderStmt[]): ShaderStmt {
	let s = new ShaderStmt();
	s.kind = kind;
	s.expr = expr;
	s.body = body;
	return s;
}

export function assignOf(target: ShaderExpr, value: ShaderExpr): ShaderStmt {
	let s = stmtOf(StmtKind.Assign, value, []);
	s.target = target;
	return s;
}
