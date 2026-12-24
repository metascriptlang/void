import { Access } from "./shaderType";
import { Intrinsic, isAtomic, isComputeOnly } from "./intrinsic";
import { ExprKind, ShaderExpr, rootOf } from "./expression";
import { AssignOp, ShaderStmt, StmtKind } from "./statement";
import {
	Builtin,
	ResourceKind,
	ShaderIo,
	ShaderModule,
	ShaderResource,
	ShaderStage,
} from "./module";
import { noted } from "./checker";

class Frame {
	nu: string[] = [];
	flow: string = "";
}

class Uniformity {
	module: ShaderModule = new ShaderModule();
	errors: string[] = [];
	sites: ShaderExpr[] = [];
}

class Walk {
	c: Uniformity = new Uniformity();
	index: int32 = -1;
	entry: string = "";
	root: boolean = true;
	loopExit: string = "";
	fnExit: string = "";
	result: string = "";
}

function copyFrame(fr: Frame): Frame {
	let out = new Frame();
	out.nu = fr.nu.slice(0);
	out.flow = fr.flow;
	return out;
}

function settled(a: Frame, b: Frame): boolean {
	for (let i = 0; i < a.nu.length; i++) {
		if ((a.nu[i] == "") != (b.nu[i] == "")) { return false; }
	}
	return (a.flow == "") == (b.flow == "");
}

function resourceSource(r: ShaderResource): string {
	if (r.access == Access.Read) { return ""; }
	return match (r.kind) {
		ResourceKind.StorageBuffer => "writable storage buffer '" + r.name + "'",
		ResourceKind.StorageTexture => "writable storage texture '" + r.name + "'",
		ResourceKind.UniformBlock | ResourceKind.Texture | ResourceKind.Sampler => "",
	};
}

function builtinWord(b: Builtin): string {
	return match (b) {
		Builtin.LocalInvocationId => "localInvocationId",
		Builtin.LocalInvocationIndex => "localInvocationIndex",
		Builtin.GlobalInvocationId => "globalInvocationId",
		_ => { throw new Error("internal: the uniformity of builtin " + b.toString()); },
	};
}

function ioSource(io: ShaderIo): string {
	if (io.builtin == Builtin.WorkgroupId || io.builtin == Builtin.NumWorkgroups) { return ""; }
	return io.builtin == Builtin.None ? "input '" + io.name + "'" :
		"builtin " + builtinWord(io.builtin);
}

function uniformWord(op: Intrinsic): string {
	return match (op) {
		Intrinsic.WorkgroupBarrier => "workgroupBarrier",
		Intrinsic.StorageBarrier => "storageBarrier",
		Intrinsic.TextureBarrier => "textureBarrier",
		Intrinsic.WorkgroupUniformLoad => "workgroupUniformLoad",
		_ => { throw new Error("internal: the uniformity of intrinsic " + op.toString()); },
	};
}

function operandsSource(w: Walk, fr: Frame, e: ShaderExpr, from: int32): string {
	let source = "";
	for (let i = from; i < e.operands.length; i++) {
		const s = sourceOf(w, fr, e.operands[i]);
		if (source == "") { source = s; }
	}
	return source;
}

function checkUniformFlow(w: Walk, fr: Frame, site: ShaderExpr): void {
	if (fr.flow == "" || w.c.sites.includes(site)) { return; }
	w.c.sites.push(site);
	const op = site.intrinsic;
	const via = w.root ? "" : " (called from entry '" + w.entry + "')";
	noted(w.c.errors, "function '" + w.c.module.functions[w.index].name + "'" + via + ": " +
		uniformWord(op) + " runs in non-uniform control flow, " + fr.flow + "; WGSL's " +
		"uniformity rule needs every invocation of the workgroup to reach it");
}

function intrinsicSource(w: Walk, fr: Frame, e: ShaderExpr): string {
	const op = e.intrinsic;
	if (isComputeOnly(op)) {
		checkUniformFlow(w, fr, e);
		return "";
	}
	if (op == Intrinsic.ArrayLength) { return ""; }
	if (op == Intrinsic.TextureDimensions || op == Intrinsic.TextureNumSamples ||
		op == Intrinsic.TextureNumLevels || op == Intrinsic.TextureNumLayers) {
		return operandsSource(w, fr, e, 1);
	}
	const read = operandsSource(w, fr, e, 0);
	return isAtomic(op) ? "an atomic result" : read;
}

function callSource(w: Walk, fr: Frame, e: ShaderExpr): string {
	const callee = w.c.module.functions[e.index];
	if (e.operands.length != callee.params.length) {
		throw new Error("internal: a call of function '" + callee.name + "' passes " +
			String(e.operands.length) + " arguments to " + String(callee.params.length) +
			" parameters");
	}
	const args = e.operands.map((o): string => sourceOf(w, fr, o));
	return walkFunction(w.c, e.index, w.entry, false, args, fr.flow);
}

function sourceOf(w: Walk, fr: Frame, e: ShaderExpr): string {
	const m = w.c.module;
	return match (e.kind) {
		ExprKind.Literal | ExprKind.Constant => "",
		ExprKind.Local => fr.nu[e.index],
		ExprKind.Param => fr.nu[m.functions[w.index].locals.length + e.index],
		ExprKind.Io => ioSource(m.ios[e.index]),
		ExprKind.Resource | ExprKind.BlockMember => resourceSource(m.resources[e.index]),
		ExprKind.Workgroup => "workgroup variable '" + m.workgroups[e.index].name + "'",
		ExprKind.Private => "private variable '" + m.privates[e.index].name + "'",
		ExprKind.Call => callSource(w, fr, e),
		ExprKind.Intrinsic => intrinsicSource(w, fr, e),
		ExprKind.Unary | ExprKind.Binary | ExprKind.Conditional | ExprKind.Construct |
			ExprKind.Convert | ExprKind.Field | ExprKind.Swizzle | ExprKind.Index =>
			operandsSource(w, fr, e, 0),
	};
}

// The non-uniform value among a place's index operands, which choose where a write lands.
function placeSource(w: Walk, fr: Frame, e: ShaderExpr): string {
	if (e.kind == ExprKind.Index) {
		const index = sourceOf(w, fr, e.operands[1]);
		const base = placeSource(w, fr, e.operands[0]);
		return index != "" ? index : base;
	}
	return e.kind == ExprKind.Field || e.kind == ExprKind.Swizzle ?
		placeSource(w, fr, e.operands[0]) : "";
}

function branchFlow(fr: Frame, what: string, test: string): string {
	return fr.flow != "" || test == "" ? fr.flow : what + " whose condition depends on " + test;
}

function walkBranches(w: Walk, fr: Frame, flow: string, lists: ShaderStmt[][]): void {
	const loopBefore = w.loopExit;
	const fnBefore = w.fnExit;
	let loopAfter = loopBefore;
	let fnAfter = fnBefore;
	let merged = fr.nu.map((): string => "");
	for (const list of lists) {
		let branch = copyFrame(fr);
		branch.flow = flow;
		w.loopExit = loopBefore;
		w.fnExit = fnBefore;
		walkStmts(w, branch, list);
		for (let i = 0; i < merged.length; i++) {
			if (merged[i] == "") { merged[i] = branch.nu[i]; }
		}
		if (loopAfter == "") { loopAfter = w.loopExit; }
		if (fnAfter == "") { fnAfter = w.fnExit; }
	}
	fr.nu = merged;
	w.loopExit = loopAfter;
	w.fnExit = fnAfter;
}

function walkLoop(w: Walk, fr: Frame, s: ShaderStmt): void {
	const outer = w.loopExit;
	w.loopExit = "";
	let head = copyFrame(fr);
	let pass = 0;
	while (true) {
		if (pass > head.nu.length + 3) {
			throw new Error("internal: the uniformity walk of a loop in function '" +
				w.c.module.functions[w.index].name + "' does not settle");
		}
		pass += 1;
		let body = copyFrame(head);
		body.flow = branchFlow(body, "a loop", sourceOf(w, body, s.expr));
		walkStmts(w, body, s.body);
		walkStmts(w, body, s.update);
		let next = copyFrame(head);
		for (let i = 0; i < next.nu.length; i++) {
			if (next.nu[i] == "") { next.nu[i] = body.nu[i]; }
		}
		if (next.flow == "") { next.flow = w.loopExit; }
		const done = settled(head, next);
		head = next;
		if (done) { break; }
	}
	fr.nu = head.nu;
	w.loopExit = outer;
}

function walkAssign(w: Walk, fr: Frame, s: ShaderStmt): void {
	const value = sourceOf(w, fr, s.expr);
	const place = placeSource(w, fr, s.target);
	const root = rootOf(s.target);
	if (root.kind != ExprKind.Local && root.kind != ExprKind.Param) { return; }
	const slot = root.kind == ExprKind.Local ? root.index :
		w.c.module.functions[w.index].locals.length + root.index;
	let incoming = value != "" ? value : place;
	if (incoming == "" && fr.flow != "") { incoming = "a write made in " + fr.flow; }
	const whole = s.target.kind == root.kind && s.assign == AssignOp.Set;
	if (whole || fr.nu[slot] == "") { fr.nu[slot] = incoming; }
}

function walkReturn(w: Walk, fr: Frame, s: ShaderStmt): void {
	const value = sourceOf(w, fr, s.expr);
	if (w.result == "") {
		w.result = value != "" || fr.flow == "" ? value : "a result returned in " + fr.flow;
	}
	leaveFunction(w, fr, "return");
}

function leaveFunction(w: Walk, fr: Frame, what: string): void {
	if (fr.flow != "" && w.fnExit == "") { w.fnExit = "an earlier " + what + " in " + fr.flow; }
}

function walkStmt(w: Walk, fr: Frame, s: ShaderStmt): void {
	if (fr.flow == "") { fr.flow = w.fnExit != "" ? w.fnExit : w.loopExit; }
	match (s.kind) {
		StmtKind.Block => { walkStmts(w, fr, s.body); },
		StmtKind.Let => {
			const value = sourceOf(w, fr, s.expr);
			fr.nu[s.local] = value != "" || fr.flow == "" ? value : "a value set in " + fr.flow;
		},
		StmtKind.Assign => { walkAssign(w, fr, s); },
		StmtKind.Call => { sourceOf(w, fr, s.expr); },
		StmtKind.If => {
			const flow = branchFlow(fr, "an if", sourceOf(w, fr, s.expr));
			walkBranches(w, fr, flow, [s.body, s.otherwise]);
		},
		StmtKind.FeatureIf => { walkBranches(w, fr, fr.flow, [s.body, s.otherwise]); },
		StmtKind.Switch => {
			const flow = branchFlow(fr, "a switch", sourceOf(w, fr, s.expr));
			let lists = s.cases.map((k): ShaderStmt[] => k.body);
			if (!s.cases.some((k) => k.isDefault)) { lists.push([]); }
			walkBranches(w, fr, flow, lists);
		},
		StmtKind.While => { walkLoop(w, fr, s); },
		StmtKind.For => {
			walkStmts(w, fr, s.init);
			walkLoop(w, fr, s);
		},
		StmtKind.Break | StmtKind.Continue => {
			if (fr.flow != "" && w.loopExit == "") {
				w.loopExit = "an earlier break or continue in " + fr.flow;
			}
		},
		StmtKind.Return => { walkReturn(w, fr, s); },
		StmtKind.Discard => { leaveFunction(w, fr, "discard"); },
	}
}

function walkStmts(w: Walk, fr: Frame, stmts: ShaderStmt[]): void {
	for (const s of stmts) { walkStmt(w, fr, s); }
}

// Walks a function as the WGSL uniformity rule reads it: a barrier or workgroup uniform load
// needs every invocation of the workgroup to reach it. A flow turns non-uniform under a
// condition that reads a non-uniform value, and after a break, continue, return or discard made
// in such a flow. A callee is walked again at each call, with its arguments' uniformity and the
// caller's flow, and answers the uniformity of its result. A workgroup or private variable
// reads as non-uniform, a conservative ceiling that workgroupUniformLoad lifts for a workgroup
// variable. Returns the first non-uniform value the function returns.
function walkFunction(
	c: Uniformity,
	index: int32,
	entry: string,
	root: boolean,
	args: string[],
	flow: string,
): string {
	const f = c.module.functions[index];
	let w = new Walk();
	w.c = c;
	w.index = index;
	w.entry = entry;
	w.root = root;
	let fr = new Frame();
	fr.nu = f.locals.map((): string => "").concat(args);
	fr.flow = flow;
	walkStmts(w, fr, f.body);
	return w.result;
}

export function uniformityErrors(m: ShaderModule): string[] {
	let c = new Uniformity();
	c.module = m;
	for (const e of c.module.entries) {
		if (e.stage != ShaderStage.Compute) { continue; }
		const f = c.module.functions[e.functionIndex];
		walkFunction(c, e.functionIndex, e.name, true, f.params.map((): string => ""), "");
	}
	return c.errors;
}
