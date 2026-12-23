import { AssignOp, ExprKind, ShaderStmt, StmtKind, rootOf } from "../ir";
import { assignOperator, isNone, swizzleText } from "../print/shaderPrinter";
import { hoistReason } from "./hoist";
import { WgslPrinter } from "./wgslPrinter";

export function splitsSwizzle(s: ShaderStmt): boolean {
	return s.kind == StmtKind.Assign && s.target.kind == ExprKind.Swizzle &&
		s.target.components.length > 1;
}

export function splitAssignment(this p: WgslPrinter, s: ShaderStmt): void {
	if (s.assign == AssignOp.Increment || s.assign == AssignOp.Decrement) {
		p.fail("an increment of a swizzle");
		return;
	}
	const value = p.claim(p.scope, "swizzled");
	const base = p.expr(s.target.operands[0]);
	p.open("");
	p.emit("let " + value + " = " + p.expr(s.expr) + ";");
	for (let k = 0; k < s.target.components.length; k++) {
		p.emit(base + "." + swizzleText([s.target.components[k]]) + " " +
			assignOperator(s.assign) + " " + value + "." + swizzleText([k as int32]) + ";");
	}
	p.close();
}

function fitsHeader(stmts: ShaderStmt[], update: boolean): boolean {
	if (stmts.length > 1) { return false; }
	if (stmts.length == 0) { return true; }
	const s = stmts[0];
	return !splitsSwizzle(s) && (s.kind == StmtKind.Assign || s.kind == StmtKind.Call ||
		!update && s.kind == StmtKind.Let);
}

export function loopStatement(this p: WgslPrinter, s: ShaderStmt): void {
	const header = fitsHeader(s.init, false) && fitsHeader(s.update, true);
	if (header && s.init.length > 0) { p.unhoistable = hoistReason(s.init[0]); }
	const init = header && s.init.length > 0 ? p.simple(s.init[0]) : "";
	p.unhoistable = "in a loop condition or update";
	const condition = isNone(s.expr) ? "" : p.expr(s.expr);
	if (header) {
		const update = s.update.length == 0 ? "" : p.simple(s.update[0]);
		p.open("for (" + init + "; " + condition + "; " + update + ")");
		p.statements(s.body);
		p.close();
		return;
	}
	p.open("");
	p.statements(s.init);
	p.open("loop");
	if (condition != "") { p.emit("if (!" + condition + ") { break; }"); }
	p.statements(s.body);
	if (s.update.length > 0) {
		p.open("continuing");
		p.statements(s.update);
		p.close();
	}
	p.close();
	p.close();
}

export function writtenParams(stmts: ShaderStmt[], written: int32[]): void {
	for (const s of stmts) {
		const root = rootOf(s.target);
		if (s.kind == StmtKind.Assign && root.kind == ExprKind.Param &&
			!written.includes(root.index)) {
			written.push(root.index);
		}
		for (const list of [s.init, s.update, s.body, s.otherwise]) {
			writtenParams(list, written);
		}
		for (const arm of s.cases) { writtenParams(arm.body, written); }
	}
}
