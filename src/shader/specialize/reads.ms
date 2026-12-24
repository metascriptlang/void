import {
	ExprKind,
	FeatureCondition,
	ShaderEntry,
	ShaderExpr,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	holds,
	irErrors,
} from "../ir";
import { unspecialized } from "../irWalk";

export struct TexturePair {
	texture: int32;
	sampler: int32;
}

export struct Reads {
	functions: int32[];
	resources: int32[];
	constants: int32[];
	ios: int32[];
	structs: int32[];
	pairs: TexturePair[];
	workgroups: int32[];
	privates: int32[];
}

export class Walk {
	module: ShaderModule = new ShaderModule();
	on: string[] = [];
	folding: boolean = false;
	reads: Reads = {
		functions: [],
		resources: [],
		constants: [],
		ios: [],
		structs: [],
		pairs: [],
		workgroups: [],
		privates: [],
	};
	errors: string[] = [];
}

export function note(list: int32[], index: int32): boolean {
	if (list.includes(index)) { return false; }
	list.push(index);
	return true;
}

function fail(w: Walk, message: string): void {
	if (!w.errors.includes(message)) { w.errors.push(message); }
}

export function walkType(w: Walk, t: ShaderType): void {
	if (t.kind == ShaderTypeKind.Struct && note(w.reads.structs, t.structIndex)) {
		for (const f of w.module.structs[t.structIndex].members) { walkType(w, f.type); }
	}
	for (const e of t.element) { walkType(w, e); }
}

function reachable(w: Walk, c: FeatureCondition, what: string): void {
	if (w.folding && !holds(c, w.on)) {
		fail(w, what + " is read in a program whose features leave it out");
	}
}

function notePair(w: Walk, e: ShaderExpr): void {
	if (e.operands.length < 2 || e.operands[0].type.kind != ShaderTypeKind.Texture ||
		e.operands[1].type.kind != ShaderTypeKind.Sampler) {
		return;
	}
	const texture = e.operands[0];
	const sampler = e.operands[1];
	if (texture.kind != ExprKind.Resource || sampler.kind != ExprKind.Resource) {
		fail(w, e.intrinsic.toString() + " takes its texture and sampler as bindings, " +
			"not as values");
		return;
	}
	if (!w.reads.pairs.some((p) => p.texture == texture.index && p.sampler == sampler.index)) {
		w.reads.pairs.push({ texture: texture.index, sampler: sampler.index });
	}
}

function walkExpr(w: Walk, e: ShaderExpr): void {
	const m = w.module;
	walkType(w, e.type);
	match (e.kind) {
		ExprKind.Constant => {
			if (note(w.reads.constants, e.index)) {
				walkType(w, m.constants[e.index].type);
				walkExpr(w, m.constants[e.index].value);
			}
		},
		ExprKind.Io => {
			if (note(w.reads.ios, e.index)) {
				reachable(w, m.ios[e.index].condition, "io '" + m.ios[e.index].name + "'");
			}
		},
		ExprKind.Resource | ExprKind.BlockMember => {
			if (note(w.reads.resources, e.index)) {
				const r = m.resources[e.index];
				reachable(w, r.condition, "resource '" + r.name + "'");
				walkType(w, r.type);
			}
		},
		ExprKind.Call => walkFunction(w, e.index),
		ExprKind.Intrinsic => notePair(w, e),
		ExprKind.Workgroup => {
			if (note(w.reads.workgroups, e.index)) { walkType(w, m.workgroups[e.index].type); }
		},
		ExprKind.Private => {
			if (note(w.reads.privates, e.index)) { walkType(w, m.privates[e.index].type); }
		},
		ExprKind.Literal | ExprKind.Local | ExprKind.Param | ExprKind.Unary | ExprKind.Binary |
			ExprKind.Conditional | ExprKind.Construct | ExprKind.Convert | ExprKind.Field |
			ExprKind.Swizzle | ExprKind.Index => {},
	}
	for (const o of e.operands) { walkExpr(w, o); }
}

function walkStmts(w: Walk, stmts: ShaderStmt[]): void {
	for (const s of stmts) {
		walkStmt(w, s);
		if (returns(s, w.on)) { return; }
	}
}

export function returns(s: ShaderStmt, on: string[]): boolean {
	if (s.kind == StmtKind.Return) { return true; }
	if (s.kind != StmtKind.FeatureIf) { return false; }
	return (holds(s.condition, on) ? s.body : s.otherwise).some((t) => returns(t, on));
}

function walkStmt(w: Walk, s: ShaderStmt): void {
	if (s.kind == StmtKind.FeatureIf) {
		if (!w.folding) {
			fail(w, "a feature branch is still undecided: specialize the module first");
			return;
		}
		walkStmts(w, holds(s.condition, w.on) ? s.body : s.otherwise);
		return;
	}
	walkExpr(w, s.expr);
	walkExpr(w, s.target);
	for (const list of [s.init, s.update, s.body, s.otherwise]) { walkStmts(w, list); }
	for (const k of s.cases) {
		for (const label of k.labels) { walkExpr(w, label); }
		walkStmts(w, k.body);
	}
}

export function walkFunction(w: Walk, index: int32): void {
	if (!note(w.reads.functions, index)) { return; }
	const f = w.module.functions[index];
	reachable(w, f.condition, "function '" + f.name + "'");
	for (const p of f.params) { walkType(w, p.type); }
	for (const l of f.locals) { walkType(w, l.type); }
	walkType(w, f.result);
	walkStmts(w, f.body);
}

function strayWorkgroup(m: ShaderModule, e: ShaderEntry, reads: Reads): string {
	if (e.stage == ShaderStage.Compute || reads.workgroups.length == 0) { return ""; }
	return "workgroup variable '" + m.workgroups[reads.workgroups[0]].name +
		"' is read outside a compute entry";
}

export function readsFrom(m: ShaderModule, functionIndex: int32): Result<Reads, string> {
	let w = new Walk();
	w.module = m;
	walkFunction(w, functionIndex);
	if (w.errors.length > 0) { return Result.err(w.errors.join("\n")); }
	return Result.ok(w.reads);
}

export function printableEntry(m: ShaderModule, entryIndex: int32): Result<Reads, string> {
	if (entryIndex < 0 || entryIndex >= m.entries.length) {
		return Result.err("entry " + String(entryIndex) + " is out of range");
	}
	const invalid = irErrors(m);
	if (invalid.length > 0) { return Result.err(invalid[0]); }
	const entry = m.entries[entryIndex];
	const entryFunction = m.functions[entry.functionIndex];
	if (entryFunction.params.length > 0 || entryFunction.result.kind != ShaderTypeKind.Void) {
		return Result.err("entry '" + entry.name + "' takes parameters or returns a value; an " +
			"entry reads and writes its stage's io");
	}
	const reads = try readsFrom(m, entry.functionIndex);
	const stray = strayWorkgroup(m, entry, reads);
	if (stray != "") { return Result.err(stray); }
	const conditioned = unspecialized(m, entry.stage, reads.resources, reads.functions);
	if (conditioned !== null) {
		return Result.err(conditioned + " is under a feature condition: specialize the module " +
			"first");
	}
	return Result.ok(reads);
}
