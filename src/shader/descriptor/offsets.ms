import {
	ExprKind,
	ShaderExpr,
	ShaderFunction,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
} from "../ir";
import { stmtExprs } from "../irWalk";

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
		ExprKind.Literal | ExprKind.Local | ExprKind.Param | ExprKind.Unary | ExprKind.Binary |
			ExprKind.Conditional | ExprKind.Intrinsic | ExprKind.Construct | ExprKind.Convert |
			ExprKind.Field | ExprKind.Swizzle | ExprKind.Index | ExprKind.Private => {},
	}
	for (const operand of e.operands) { shiftExpr(o, operand); }
}

export function shiftStmts(o: Offsets, stmts: ShaderStmt[]): void {
	stmtExprs(stmts, (e) => shiftExpr(o, e));
}

export function shiftFunction(o: Offsets, f: ShaderFunction): void {
	for (const v of f.params.concat(f.locals)) { shiftType(o, v.type); }
	shiftType(o, f.result);
	shiftStmts(o, f.body);
}
