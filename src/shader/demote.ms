import {
	ExprKind,
	ResourceKind,
	ScalarKind,
	ShaderExpr,
	ShaderField,
	ShaderFunction,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderTypeKind,
	StmtKind,
	UnaryOp,
	assignOf,
	exprOf,
	isEffect,
	literal,
	scalarType,
	rootOf,
	stmtOf,
} from "./ir";
import { functionWith, moduleWith, stmtWith } from "./ir/copy";
import { discards, functionOrder } from "./irWalk";

// WGSL's discard demotes the invocation to a helper: it runs on, so the derivatives its quad
// takes stay defined, and only its writes are dropped. A target whose discard ends the
// invocation gets that meaning as Tint's DemoteToHelper gives it
// (src/tint/lang/core/ir/transform/demote_to_helper.cc): a discard raises a flag, a write to
// storage waits for the flag to be clear, and the entry discards when it returns.
class Demotion {
	module: ShaderModule = new ShaderModule();
	flag: ShaderExpr = new ShaderExpr();
	entry: int32 = -1;
	errors: string[] = [];
}

function hasIntrinsicEffect(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Intrinsic && isEffect(e.intrinsic) ||
		e.operands.some((o) => hasIntrinsicEffect(o));
}

function writesStorage(d: Demotion, s: ShaderStmt): boolean {
	const root = rootOf(s.target);
	return s.kind == StmtKind.Assign && root.kind == ExprKind.Resource &&
		d.module.resources[root.index].kind == ResourceKind.StorageBuffer;
}

function unlessDemoted(d: Demotion, s: ShaderStmt): ShaderStmt {
	let clear = exprOf(ExprKind.Unary, d.flag.type, -1, [d.flag]);
	clear.unary = UnaryOp.Not;
	return stmtOf(StmtKind.If, clear, [s]);
}

function discardIfDemoted(d: Demotion): ShaderStmt {
	return stmtOf(StmtKind.If, d.flag, [stmtOf(StmtKind.Discard, new ShaderExpr(), [])]);
}

function lowered(d: Demotion, stmts: ShaderStmt[], owner: string, entry: boolean): ShaderStmt[] {
	let out: ShaderStmt[] = [];
	for (const s of stmts) {
		if (s.kind == StmtKind.Discard) {
			out.push(assignOf(d.flag, literal(d.flag.type, 1.0)));
			continue;
		}
		if (s.kind == StmtKind.Return && entry) { out.push(discardIfDemoted(d)); }
		const copy = stmtWith(s, (nested) => lowered(d, nested, owner, entry));
		const effect = s.kind == StmtKind.Call && s.expr.kind == ExprKind.Intrinsic &&
			isEffect(s.expr.intrinsic);
		if (effect || writesStorage(d, s)) {
			out.push(unlessDemoted(d, copy));
			continue;
		}
		if (hasIntrinsicEffect(s.expr) || hasIntrinsicEffect(s.target)) {
			d.errors.push(owner + ": an atomic or texture store whose result is read, in a " +
				"fragment program that discards, has no demote lowering yet");
		}
		out.push(copy);
	}
	return out;
}

function demotedFunction(d: Demotion, index: int32): ShaderFunction {
	const f = d.module.functions[index];
	const owner = "function '" + f.name + "'";
	const entry = index == d.entry;
	let out = functionWith(f, lowered(d, f.body, owner, entry));
	const last = f.body.length > 0 ? f.body[f.body.length - 1].kind : StmtKind.Block;
	if (entry && last != StmtKind.Return) { out.body.push(discardIfDemoted(d)); }
	if (!entry && f.result.kind != ShaderTypeKind.Void && last != StmtKind.Return) {
		d.errors.push(owner + " can end without a return once its discard no longer ends the " +
			"invocation; return on every path");
	}
	return out;
}

export function demotedDiscards(m: ShaderModule, entryIndex: int32): Result<ShaderModule, string> {
	if (entryIndex < 0 || entryIndex >= m.entries.length) { return Result.ok(m); }
	const entry = m.entries[entryIndex];
	if (entry.stage != ShaderStage.Fragment) { return Result.ok(m); }
	let reached: int32[] = [];
	functionOrder(m, entry.functionIndex, [], reached);
	if (!reached.some((f) => discards(m.functions[f].body))) { return Result.ok(m); }

	let flag = new ShaderField();
	flag.name = "demoted";
	flag.type = scalarType(ScalarKind.Bool);
	let d = new Demotion();
	d.module = m;
	d.entry = entry.functionIndex;
	d.flag = exprOf(ExprKind.Private, flag.type, m.privates.length as int32, []);
	let out = moduleWith(m, m.functions.map((f, i) => reached.includes(i as int32) ?
		demotedFunction(d, i as int32) : f));
	out.privates = m.privates.concat([flag]);
	if (d.errors.length > 0) { return Result.err("demote: " + d.errors.join("; ")); }
	return Result.ok(out);
}
