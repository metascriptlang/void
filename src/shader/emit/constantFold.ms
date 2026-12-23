import { Node } from "std/meta";
import {
	ExprKind,
	OFFSET_MAX,
	OFFSET_MIN,
	ScalarKind,
	ShaderExpr,
	ShaderTypeKind,
	UnaryOp,
	exprOf,
	hasOffset,
	isSampling,
	literal,
	offsetRows,
	sampleBase,
	vectorType,
} from "../ir";
import { Lowering } from "./lowering";
import { fail } from "./refusal";

function folded(this l: Lowering, e: ShaderExpr): ShaderExpr {
	if (e.kind == ExprKind.Constant) { return l.folded(l.module.constants[e.index].value); }
	const known = e.kind == ExprKind.Local ?
		l.scope.constLocals.find((c) => c.index == e.index) : null;
	return known == null ? e : l.folded(known.value);
}

function integerConstant(this l: Lowering, of: ShaderExpr): ShaderExpr | null {
	const e = l.folded(of);
	if (e.kind == ExprKind.Literal && e.type.scalar == ScalarKind.I32) { return e; }
	if (e.kind == ExprKind.Unary && e.unary == UnaryOp.Negate) {
		const inner = l.integerConstant(e.operands[0]);
		return inner == null ? null : literal(inner.type, -inner.value);
	}
	return null;
}

export function constantExpr(this l: Lowering, of: ShaderExpr): boolean {
	const e = l.folded(of);
	return match (e.kind) {
		ExprKind.Literal => true,
		ExprKind.Unary | ExprKind.Binary | ExprKind.Construct | ExprKind.Convert |
			ExprKind.Conditional => e.operands.every((o) => l.constantExpr(o)),
		_ => false,
	};
}

export function zeroComponent(this l: Lowering, of: ShaderExpr): boolean {
	const e = l.folded(of);
	if (e.kind == ExprKind.Literal) { return e.value == 0.0; }
	if (e.kind == ExprKind.Unary && e.unary == UnaryOp.Negate) {
		return l.zeroComponent(e.operands[0]);
	}
	if (e.kind == ExprKind.Convert && e.operands[0].type.scalar != ScalarKind.F32) {
		return l.zeroComponent(e.operands[0]);
	}
	return e.kind == ExprKind.Construct && e.operands.some((o) => l.zeroComponent(o));
}

function constantParts(this l: Lowering, of: ShaderExpr): ShaderExpr[] {
	let parts: ShaderExpr[] = [];
	const e = l.folded(of);
	if (e.kind != ExprKind.Construct || e.type.kind != ShaderTypeKind.Vector ||
		e.type.scalar != ScalarKind.I32) {
		return parts;
	}
	for (const o of e.operands) {
		const part = l.integerConstant(o);
		if (part == null) { return []; }
		parts.push(part);
	}
	return parts;
}

export @comptime function withConstantOffset(
	this l: Lowering,
	n: Node,
	name: string,
	call: ShaderExpr,
): ShaderExpr {
	if (call.kind != ExprKind.Intrinsic || !isSampling(call.intrinsic) || !hasOffset(call)) {
		return call;
	}
	const at = sampleBase(call);
	const rows = offsetRows(call.operands[0].type.shape);
	if (rows == 0) {
		fail(n, name + " takes no offset on this texture, as WGSL's");
	}
	let parts = l.constantParts(call.operands[at]);
	if (parts.length == 1) {
		const only = parts[0];
		parts = [];
		for (let i = 0; i < rows; i++) { parts.push(literal(only.type, only.value)); }
	}
	if (parts.length != rows) {
		fail(n, name + " takes a constant offset: a vec" + String(rows) +
			"i of integer literals, or a const of one (a let, or a const of runtime values, " +
			"is not a const-expression), as WGSL's");
	}
	for (const part of parts) {
		if (part.value < OFFSET_MIN || part.value > OFFSET_MAX) {
			fail(n, name + " takes a constant offset in [-8, 7], as WGSL's, not " +
				String(part.value));
		}
	}
	call.operands[at] = exprOf(ExprKind.Construct, vectorType(ScalarKind.I32, rows), -1, parts);
	return call;
}
