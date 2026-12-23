import {
	ConditionKind,
	DeclarationKind,
	ExprKind,
	IoDirection,
	ShaderExpr,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	assignOf,
	conditionOf,
	exprOf,
	irErrors,
	sameShaderType,
	stmtOf,
} from "../ir";
import { irFromText } from "../irText";
import { specialize, withoutUnread } from "../specialize";
import { Offsets, shiftExpr, shiftStmts, shiftType } from "./offsets";

function sameResourceType(m: ShaderModule, a: ShaderType, b: ShaderType): boolean {
	if (a.kind != ShaderTypeKind.Struct || b.kind != ShaderTypeKind.Struct) {
		return sameShaderType(a, b);
	}
	const x = m.structs[a.structIndex];
	const y = m.structs[b.structIndex];
	if (x.name != y.name || x.members.length != y.members.length) { return false; }
	for (let i = 0; i < x.members.length; i++) {
		if (x.members[i].name != y.members[i].name ||
			!sameResourceType(m, x.members[i].type, y.members[i].type)) {
			return false;
		}
	}
	return true;
}

function append(into: ShaderModule, from: ShaderModule): void {
	const stage = from.entries[0].stage;
	let next = into.ios.length as int32;
	let ios: int32[] = [];
	for (const io of from.ios) {
		ios.push(io.stage == stage ? next : -1);
		if (io.stage == stage) { next++; }
	}
	let structs: int32[] = [];
	for (let i = 0; i < from.structs.length; i++) {
		structs.push((into.structs.length + i) as int32);
	}
	let o: Offsets = {
		structs,
		constants: into.constants.length as int32,
		resources: [],
		ios,
		functions: into.functions.length as int32,
		workgroups: into.workgroups.length as int32,
	};
	for (const s of from.structs) {
		for (const f of s.members) { shiftType(o, f.type); }
		into.structs.push(s);
	}
	for (const c of from.constants) {
		shiftType(o, c.type);
		shiftExpr(o, c.value);
		into.constants.push(c);
	}
	for (const r of from.resources) {
		shiftType(o, r.type);
		const same = into.resources.findIndex((held) => held.name == r.name &&
			held.kind == r.kind && held.group == r.group && held.binding == r.binding &&
			sameResourceType(into, held.type, r.type));
		if (same < 0) {
			o.resources.push(into.resources.length as int32);
			into.resources.push(r);
			continue;
		}
		o.resources.push(same as int32);
		const held = into.resources[same];
		if (held.condition.kind != ConditionKind.Always) {
			held.condition = r.condition.kind == ConditionKind.Always ? r.condition :
				conditionOf(ConditionKind.Any, [held.condition, r.condition]);
		}
	}
	for (const io of from.ios) {
		if (io.stage != stage) { continue; }
		shiftType(o, io.type);
		into.ios.push(io);
	}
	for (const f of from.functions) {
		for (const p of f.params) { shiftType(o, p.type); }
		for (const l of f.locals) { shiftType(o, l.type); }
		shiftType(o, f.result);
		shiftStmts(o, f.body);
		into.functions.push(f);
	}
	for (const w of from.workgroups) {
		shiftType(o, w.type);
		into.workgroups.push(w);
	}
	for (const e of from.entries) {
		e.functionIndex += o.functions;
		into.entries.push(e);
	}
	for (const d of from.declarations) {
		d.index = match (d.kind) {
			DeclarationKind.Struct => o.structs[d.index],
			DeclarationKind.Constant => d.index + o.constants,
			DeclarationKind.Function => d.index + o.functions,
			DeclarationKind.Workgroup => d.index + o.workgroups,
		};
		into.declarations.push(d);
	}
}

const parsedStages: Map<string, ShaderModule> = new Map();

// A stage text is parsed once per process and each program specializes a copy of it, as Heaps
// unserializes a shader's source once per class and specializes instances from it
// (hxsl/Shader.hx:22-33, hxsl/SharedShader.hx:50-61, :142-199 @25f9a88f).
function parsedStage(text: string): Result<ShaderModule, string> {
	const held = parsedStages.get(text);
	if (held !== undefined) { return Result.ok(held); }
	const lowered = irFromText(text);
	if (lowered.ok) { parsedStages.set(text, lowered.value); }
	return lowered;
}

export function stageModule(text: string, on: string[], what: string):
	Result<ShaderModule, string> {
	const lowered = parsedStage(text);
	if (!lowered.ok) { return Result.err(what + ": " + lowered.error); }
	const specialized = specialize(lowered.value, on);
	if (!specialized.ok) { return Result.err(what + ": " + specialized.error); }
	return Result.ok(specialized.value);
}

function returnsWritten(stmts: ShaderStmt[], output: ShaderExpr): ShaderStmt[] {
	let out: ShaderStmt[] = [];
	for (const s of stmts) {
		s.init = returnsWritten(s.init, output);
		s.update = returnsWritten(s.update, output);
		s.body = returnsWritten(s.body, output);
		s.otherwise = returnsWritten(s.otherwise, output);
		for (const k of s.cases) { k.body = returnsWritten(k.body, output); }
		if (s.kind == StmtKind.Return && s.expr.type.kind != ShaderTypeKind.Void) {
			out.push(assignOf(exprOf(ExprKind.Io, output.type, output.index, []), s.expr));
			out.push(stmtOf(StmtKind.Return, new ShaderExpr(), []));
		} else {
			out.push(s);
		}
	}
	return out;
}

// The IR lets an entry `return` its single colour; printGlsl450 writes it to the stage's output,
// the other printers print what is there, so the write is spelled out here.
function colourWritten(m: ShaderModule): void {
	for (const e of m.entries) {
		const index = m.ios.findIndex((io) => io.stage == e.stage &&
			io.direction == IoDirection.Out);
		if (index < 0) { continue; }
		const output = exprOf(ExprKind.Io, m.ios[index].type, index as int32, []);
		let f = m.functions[e.functionIndex];
		f.body = returnsWritten(f.body, output);
	}
}

export function checked(m: ShaderModule, what: string): Result<ShaderModule, string> {
	const kept = try withoutUnread(m);
	const broken = irErrors(kept);
	if (broken.length > 0) { return Result.err(what + ": " + broken[0]); }
	return Result.ok(kept);
}

export function joinedProgram(vertexText: string, fragmentText: string, on: string[]):
	Result<ShaderModule, string> {
	let m = try stageModule(vertexText, on, "the vertex stage");
	const fragment = try stageModule(fragmentText, on, "the fragment stage");
	append(m, fragment);
	if (m.entries.length != 2 || m.entries[0].stage != ShaderStage.Vertex ||
		m.entries[1].stage != ShaderStage.Fragment) {
		return Result.err("a program is one vertex and one fragment entry");
	}
	colourWritten(m);
	return Result.ok(m);
}

export function programModule(vertexText: string, fragmentText: string, on: string[]):
	Result<ShaderModule, string> {
	return checked(try joinedProgram(vertexText, fragmentText, on), "the program");
}

export function computeModule(text: string, on: string[]): Result<ShaderModule, string> {
	let m = try stageModule(text, on, "the compute stage");
	if (m.entries.length != 1 || m.entries[0].stage != ShaderStage.Compute) {
		return Result.err("a compute program is one compute entry");
	}
	colourWritten(m);
	return checked(m, "the compute program");
}
