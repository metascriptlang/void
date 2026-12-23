import { ExprKind, ShaderExpr, ShaderStmt, ShaderType, ShaderTypeKind } from "../ir";

export struct Offsets {
	structs: int32[];
	constants: int32;
	resources: int32[];
	ios: int32[];
	functions: int32;
	workgroups: int32;
}

export function shiftType(o: Offsets, t: ShaderType): void {
	if (t.kind == ShaderTypeKind.Struct) { t.structIndex = o.structs[t.structIndex]; }
	for (const e of t.element) { shiftType(o, e); }
}

export function shiftExpr(o: Offsets, e: ShaderExpr): void {
	shiftType(o, e.type);
	match (e.kind) {
		ExprKind.Constant => { e.index += o.constants; },
		ExprKind.Io => { e.index = o.ios[e.index]; },
		ExprKind.Resource | ExprKind.BlockMember => { e.index = o.resources[e.index]; },
		ExprKind.Call => { e.index += o.functions; },
		ExprKind.Workgroup => { e.index += o.workgroups; },
		_ => {},
	}
	for (const operand of e.operands) { shiftExpr(o, operand); }
}

export function shiftStmts(o: Offsets, stmts: ShaderStmt[]): void {
	for (const s of stmts) {
		shiftExpr(o, s.target);
		shiftExpr(o, s.expr);
		for (const list of [s.init, s.update, s.body, s.otherwise]) { shiftStmts(o, list); }
		for (const k of s.cases) {
			for (const label of k.labels) { shiftExpr(o, label); }
			shiftStmts(o, k.body);
		}
	}
}
