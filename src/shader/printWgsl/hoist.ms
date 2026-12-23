import { ExprKind, ShaderExpr, ShaderStmt, isEffect } from "../ir";
import { hasCallOrEffect } from "../irWalk";

function runsEffect(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Call || e.kind == ExprKind.Intrinsic && isEffect(e.intrinsic);
}

// select evaluates both arms, so a conditional with a call in an arm becomes a var assigned in
// an if/else ahead of its statement.
export function isHoisted(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Conditional &&
		(hasCallOrEffect(e.operands[1]) || hasCallOrEffect(e.operands[2]));
}

export function hoists(e: ShaderExpr): boolean {
	return isHoisted(e) || e.operands.some((o) => hoists(o));
}

function bareEffect(e: ShaderExpr): boolean {
	if (isHoisted(e)) { return false; }
	return runsEffect(e) || e.operands.some((o) => bareEffect(o));
}

function keepsOrder(e: ShaderExpr): boolean {
	if (!isHoisted(e) && hoists(e) && bareEffect(e)) { return false; }
	return !e.operands.some((o) => !keepsOrder(o));
}

export function hoistReason(s: ShaderStmt): string {
	const parts = [s.target, s.expr];
	const hoisting = parts.some((e) => hoists(e));
	const ordered = !parts.some((e) => !keepsOrder(e)) &&
		!(hoisting && parts.some((e) => bareEffect(e)));
	return ordered ? "" : "beside a call it would run ahead of";
}
