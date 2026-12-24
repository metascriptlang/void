import {
	Access,
	AssignOp,
	BinaryOp,
	ExprKind,
	IoDirection,
	ShaderExpr,
	ShaderStmt,
	StmtKind,
	isUniformLoad,
	rootOf,
} from "../ir";
import { isNone } from "../print/shaderPrinter";
import { Op } from "./instructions";
import { wordOf } from "./literals";
import { Spirv, fail, fresh, nullConstant } from "./spirv";
import { typeId } from "./types";
import { branch, emit, label, typed } from "./code";
import { scalarConstant, splat } from "./constants";
import { isPlace, pointer } from "./places";
import { arithmetic } from "./operators";
import { workgroupBarrier } from "./atomics";

function assignBinary(op: AssignOp): BinaryOp {
	return match (op) {
		AssignOp.Sub | AssignOp.Decrement => BinaryOp.Sub,
		AssignOp.Mul => BinaryOp.Mul,
		AssignOp.Div => BinaryOp.Div,
		AssignOp.Mod => BinaryOp.Mod,
		AssignOp.Set | AssignOp.Add | AssignOp.Increment => BinaryOp.Add,
	};
}

function writable(this p: Spirv, target: ShaderExpr): boolean {
	const root = rootOf(target);
	const m = p.module;
	if (root.kind == ExprKind.Io && m.ios[root.index].direction == IoDirection.In) {
		p.fail("a write to input io '" + m.ios[root.index].name + "'");
		return false;
	}
	if (root.kind == ExprKind.BlockMember) {
		p.fail("a write to uniform block '" + m.resources[root.index].name + "'");
		return false;
	}
	if (root.kind == ExprKind.Resource && m.resources[root.index].access == Access.Read) {
		p.fail("a write to read-only storage buffer '" + m.resources[root.index].name + "'");
		return false;
	}
	return true;
}

function swizzleAssign(this p: Spirv, s: ShaderStmt): void {
	const target = s.target;
	const base = target.operands[0];
	if (s.assign == AssignOp.Increment || s.assign == AssignOp.Decrement) {
		p.fail("an increment of a swizzle");
		return;
	}
	if (!p.isPlace(base)) {
		p.fail("a write to a " + base.kind.toString() + ", which is no variable");
		return;
	}
	if (!p.writable(base)) { return; }
	const rhs = p.value(s.expr);
	const place = p.pointer(base);
	const vector = p.typeId(base.type);
	const old = p.typed(Op.Load, vector, [place.id]);
	let part = rhs;
	if (s.assign != AssignOp.Set) {
		const current = p.typed(Op.VectorShuffle, p.typeId(target.type),
			[old, old].concat(target.components));
		part = p.arithmetic(assignBinary(s.assign), target.type, target.type, current,
			s.expr.type, rhs);
	}
	let picks: int32[] = [];
	for (let c: int32 = 0; c < base.type.rows; c++) {
		const k = target.components.findIndex((x) => x == c) as int32;
		picks.push(k < 0 ? c : base.type.rows + k);
	}
	p.emit(Op.Store, [place.id, p.typed(Op.VectorShuffle, vector, [old, part].concat(picks))]);
}

function assign(this p: Spirv, s: ShaderStmt): void {
	const target = s.target;
	if (target.kind == ExprKind.Swizzle && target.components.length > 1) {
		p.swizzleAssign(s);
		return;
	}
	if (!p.isPlace(target)) {
		p.fail("a write to a " + target.kind.toString() + ", which is no variable");
		return;
	}
	if (!p.writable(target)) { return; }
	const place = p.pointer(target);
	p.emit(Op.Store, [place.id, p.assigned(s, place.id)]);
}

function assigned(this p: Spirv, s: ShaderStmt, place: int32): int32 {
	const t = s.target.type;
	const op = assignBinary(s.assign);
	return match (s.assign) {
		AssignOp.Set => p.value(s.expr),
		AssignOp.Increment | AssignOp.Decrement => {
			const old = p.typed(Op.Load, p.typeId(t), [place]);
			const one = p.splat(t, p.scalarConstant(t.scalar, 1.0));
			return p.arithmetic(op, t, t, old, t, one);
		},
		_ => {
			const rhs = p.value(s.expr);
			const old = p.typed(Op.Load, p.typeId(t), [place]);
			return p.arithmetic(op, t, t, old, s.expr.type, rhs);
		},
	};
}

export function stmts(this p: Spirv, list: ShaderStmt[]): void {
	for (const s of list) {
		if (p.terminated || p.error != "") { return; }
		p.stmt(s);
	}
}

function ifStmt(this p: Spirv, s: ShaderStmt): void {
	const c = p.value(s.expr);
	const merge = p.fresh();
	const yes = p.fresh();
	const otherwise = s.otherwise.length > 0;
	const no = otherwise ? p.fresh() : merge;
	p.emit(Op.SelectionMerge, [merge, 0]);
	p.emit(Op.BranchConditional, [c, yes, no]);
	p.label(yes);
	p.stmts(s.body);
	if (!p.terminated) { p.branch(merge); }
	if (otherwise) {
		p.label(no);
		p.stmts(s.otherwise);
		if (!p.terminated) { p.branch(merge); }
	}
	p.label(merge);
}

function loop(
	this p: Spirv,
	condition: ShaderExpr,
	body: ShaderStmt[],
	update: ShaderStmt[],
): void {
	const header = p.fresh();
	const start = p.fresh();
	const next = p.fresh();
	const merge = p.fresh();
	p.branch(header);
	p.label(header);
	p.emit(Op.LoopMerge, [merge, next, 0]);
	p.branch(start);
	p.label(start);
	if (!isNone(condition)) {
		const c = p.value(condition);
		const stay = p.fresh();
		const leave = p.fresh();
		p.emit(Op.SelectionMerge, [stay, 0]);
		p.emit(Op.BranchConditional, [c, stay, leave]);
		p.label(leave);
		p.branch(merge);
		p.label(stay);
	}
	p.breaks.push(merge);
	p.continues.push(next);
	p.stmts(body);
	if (!p.terminated) { p.branch(next); }
	p.breaks.pop();
	p.continues.pop();
	p.label(next);
	p.stmts(update);
	if (!p.terminated) { p.branch(header); }
	p.label(merge);
}

function switchStmt(this p: Spirv, s: ShaderStmt): void {
	const selector = p.value(s.expr);
	const merge = p.fresh();
	const labels = s.cases.map((): int32 => p.fresh());
	const fallback = s.cases.findIndex((k) => k.isDefault);
	let targets: int32[] = [selector, fallback < 0 ? merge : labels[fallback]];
	for (let i: int32 = 0; i < s.cases.length; i++) {
		for (const l of s.cases[i].labels) {
			if (l.kind != ExprKind.Literal) {
				p.fail("a switch case label that is no literal");
				return;
			}
			targets.push(wordOf(l.value));
			targets.push(labels[i]);
		}
	}
	p.emit(Op.SelectionMerge, [merge, 0]);
	p.emit(Op.Switch, targets);
	p.terminated = true;
	p.breaks.push(merge);
	for (let i: int32 = 0; i < s.cases.length; i++) {
		p.label(labels[i]);
		p.stmts(s.cases[i].body);
		if (!p.terminated) { p.branch(merge); }
	}
	p.breaks.pop();
	p.label(merge);
}

function jump(this p: Spirv, targets: int32[], what: string): void {
	if (targets.length == 0) {
		p.fail("a " + what + " outside a loop");
		return;
	}
	p.branch(targets[targets.length - 1]);
}

function stmt(this p: Spirv, s: ShaderStmt): void {
	match (s.kind) {
		StmtKind.Block => { p.stmts(s.body); },
		StmtKind.Let => {
			const local = p.fn.locals[s.local];
			const bracketed = isUniformLoad(s.expr);
			if (bracketed) { p.workgroupBarrier(); }
			const init = isNone(s.expr) ?
				p.nullConstant(p.typeId(local.type)) : p.value(s.expr);
			p.emit(Op.Store, [p.localVars[s.local], init]);
			if (bracketed) { p.workgroupBarrier(); }
		},
		StmtKind.Assign => { p.assign(s); },
		StmtKind.Call => {
			const _discarded = p.value(s.expr);
		},
		StmtKind.If => { p.ifStmt(s); },
		StmtKind.FeatureIf => {
			p.fail("a feature branch is still undecided: specialize the module first");
		},
		StmtKind.While => { p.loop(s.expr, s.body, []); },
		StmtKind.For => {
			p.stmts(s.init);
			p.loop(s.expr, s.body, s.update);
		},
		StmtKind.Switch => { p.switchStmt(s); },
		StmtKind.Break => { p.jump(p.breaks, "break"); },
		StmtKind.Continue => { p.jump(p.continues, "continue"); },
		StmtKind.Return => {
			if (isNone(s.expr)) {
				p.emit(Op.Return, []);
			} else {
				const result = p.value(s.expr);
				p.emit(Op.ReturnValue, [result]);
			}
			p.terminated = true;
		},
		StmtKind.Discard => {
			p.emit(Op.Kill, []);
			p.terminated = true;
		},
	}
}
