import {
	DeclarationKind,
	ExprKind,
	ShaderCase,
	ShaderConstant,
	ShaderDeclaration,
	ShaderEntry,
	ShaderExpr,
	ShaderField,
	ShaderFunction,
	ShaderIo,
	ShaderModule,
	ShaderResource,
	ShaderStmt,
	ShaderStruct,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	holds,
} from "./ir";
import { Reads, Walk, note, returns, walkFunction, walkType } from "./specialize/reads";
export { Reads, TexturePair, printableEntry, readsFrom } from "./specialize/reads";

struct Remap {
	on: string[];
	structs: int32[];
	constants: int32[];
	resources: int32[];
	ios: int32[];
	functions: int32[];
	workgroups: int32[];
}

function keptIndices(count: int32, kept: int32[]): int32[] {
	let map: int32[] = [];
	let next = 0;
	for (let i = 0; i < count; i++) {
		if (kept.includes(i)) {
			map.push(next);
			next++;
		} else {
			map.push(-1);
		}
	}
	return map;
}

function copyType(r: Remap, t: ShaderType): ShaderType {
	let c = new ShaderType();
	c.kind = t.kind;
	c.scalar = t.scalar;
	c.rows = t.rows;
	c.columns = t.columns;
	c.length = t.length;
	c.element = t.element.map((e) => copyType(r, e));
	c.structIndex = t.kind == ShaderTypeKind.Struct ? r.structs[t.structIndex] : t.structIndex;
	c.shape = t.shape;
	c.format = t.format;
	c.access = t.access;
	return c;
}

function copyField(r: Remap, f: ShaderField): ShaderField {
	let c = new ShaderField();
	c.name = f.name;
	c.type = copyType(r, f.type);
	return c;
}

function copyExpr(r: Remap, e: ShaderExpr): ShaderExpr {
	let c = new ShaderExpr();
	c.kind = e.kind;
	c.type = copyType(r, e.type);
	c.value = e.value;
	c.index = match (e.kind) {
		ExprKind.Constant => r.constants[e.index],
		ExprKind.Io => r.ios[e.index],
		ExprKind.Resource | ExprKind.BlockMember => r.resources[e.index],
		ExprKind.Call => r.functions[e.index],
		ExprKind.Workgroup => r.workgroups[e.index],
		_ => e.index,
	};
	c.member = e.member;
	c.unary = e.unary;
	c.binary = e.binary;
	c.intrinsic = e.intrinsic;
	c.components = e.components.map((n) => n);
	c.rgba = e.rgba;
	c.operands = e.operands.map((o) => copyExpr(r, o));
	return c;
}

function copyStmts(r: Remap, stmts: ShaderStmt[]): ShaderStmt[] {
	let out: ShaderStmt[] = [];
	for (const s of stmts) {
		if (s.kind != StmtKind.FeatureIf) {
			out.push(copyStmt(r, s));
			if (s.kind == StmtKind.Return) { break; }
			continue;
		}
		for (const inner of copyStmts(r, holds(s.condition, r.on) ? s.body : s.otherwise)) {
			out.push(inner);
		}
		if (returns(s, r.on)) { break; }
	}
	return out;
}

function copyStmt(r: Remap, s: ShaderStmt): ShaderStmt {
	let c = new ShaderStmt();
	c.kind = s.kind;
	c.local = s.local;
	c.assign = s.assign;
	c.target = copyExpr(r, s.target);
	c.expr = copyExpr(r, s.expr);
	c.init = copyStmts(r, s.init);
	c.update = copyStmts(r, s.update);
	c.body = copyStmts(r, s.body);
	c.otherwise = copyStmts(r, s.otherwise);
	c.cases = s.cases.map((k) => {
		let copied = new ShaderCase();
		copied.labels = k.labels.map((label) => copyExpr(r, label));
		copied.isDefault = k.isDefault;
		copied.body = copyStmts(r, k.body);
		return copied;
	});
	return c;
}

export function specialize(m: ShaderModule, on: string[]): Result<ShaderModule, string> {
	let w = new Walk();
	w.module = m;
	w.on = on;
	w.folding = true;
	for (const e of m.entries) { walkFunction(w, e.functionIndex); }
	if (m.entries.length == 0 && m.functions.length > 0) {
		walkFunction(w, (m.functions.length - 1) as int32);
	}
	let ios: int32[] = [];
	for (let i = 0; i < m.ios.length; i++) {
		if (holds(m.ios[i].condition, on)) {
			ios.push(i);
			walkType(w, m.ios[i].type);
		}
	}
	for (let i = 0; i < m.resources.length; i++) {
		if (note(w.reads.resources, i)) { walkType(w, m.resources[i].type); }
	}
	if (w.errors.length > 0) { return Result.err(w.errors.join("\n")); }
	return Result.ok(rebuilt(m, on, w.reads, ios));
}

export function withoutUnread(m: ShaderModule): Result<ShaderModule, string> {
	let w = new Walk();
	w.module = m;
	for (const e of m.entries) { walkFunction(w, e.functionIndex); }
	let ios: int32[] = [];
	for (let i = 0; i < m.ios.length; i++) {
		ios.push(i);
		walkType(w, m.ios[i].type);
	}
	if (w.errors.length > 0) { return Result.err(w.errors.join("\n")); }
	return Result.ok(rebuilt(m, [], w.reads, ios));
}

function rebuilt(m: ShaderModule, on: string[], reads: Reads, ios: int32[]): ShaderModule {
	const r: Remap = {
		on,
		structs: keptIndices(m.structs.length as int32, reads.structs),
		constants: keptIndices(m.constants.length as int32, reads.constants),
		resources: keptIndices(m.resources.length as int32, reads.resources),
		ios: keptIndices(m.ios.length as int32, ios),
		functions: keptIndices(m.functions.length as int32, reads.functions),
		workgroups: keptIndices(m.workgroups.length as int32, reads.workgroups),
	};

	let out = new ShaderModule();
	for (let i = 0; i < m.structs.length; i++) {
		if (r.structs[i] < 0) { continue; }
		let s = new ShaderStruct();
		s.name = m.structs[i].name;
		s.members = m.structs[i].members.map((f) => copyField(r, f));
		out.structs.push(s);
	}
	for (let i = 0; i < m.constants.length; i++) {
		if (r.constants[i] < 0) { continue; }
		let c = new ShaderConstant();
		c.name = m.constants[i].name;
		c.type = copyType(r, m.constants[i].type);
		c.value = copyExpr(r, m.constants[i].value);
		out.constants.push(c);
	}
	for (let i = 0; i < m.resources.length; i++) {
		if (r.resources[i] < 0) { continue; }
		const from = m.resources[i];
		let c = new ShaderResource();
		c.kind = from.kind;
		c.name = from.name;
		c.group = from.group;
		c.binding = from.binding;
		c.type = copyType(r, from.type);
		c.access = from.access;
		c.sampleType = from.sampleType;
		c.samplerType = from.samplerType;
		out.resources.push(c);
	}
	for (let i = 0; i < m.ios.length; i++) {
		if (r.ios[i] < 0) { continue; }
		const from = m.ios[i];
		let c = new ShaderIo();
		c.name = from.name;
		c.stage = from.stage;
		c.direction = from.direction;
		c.type = copyType(r, from.type);
		c.location = from.location;
		c.builtin = from.builtin;
		c.interpolation = from.interpolation;
		c.sampling = from.sampling;
		out.ios.push(c);
	}
	for (let i = 0; i < m.functions.length; i++) {
		if (r.functions[i] < 0) { continue; }
		const from = m.functions[i];
		let c = new ShaderFunction();
		c.name = from.name;
		c.params = from.params.map((f) => copyField(r, f));
		c.locals = from.locals.map((f) => copyField(r, f));
		c.result = copyType(r, from.result);
		c.body = copyStmts(r, from.body);
		out.functions.push(c);
	}
	for (let i = 0; i < m.workgroups.length; i++) {
		if (r.workgroups[i] >= 0) { out.workgroups.push(copyField(r, m.workgroups[i])); }
	}
	for (const e of m.entries) {
		let c = new ShaderEntry();
		c.name = e.name;
		c.stage = e.stage;
		c.functionIndex = r.functions[e.functionIndex];
		c.workgroupSize = e.workgroupSize.map((n) => n);
		out.entries.push(c);
	}
	for (const d of m.declarations) {
		const index = match (d.kind) {
			DeclarationKind.Struct => r.structs[d.index],
			DeclarationKind.Constant => r.constants[d.index],
			DeclarationKind.Function => r.functions[d.index],
			DeclarationKind.Workgroup => r.workgroups[d.index],
		};
		if (index < 0) { continue; }
		let c = new ShaderDeclaration();
		c.kind = d.kind;
		c.index = index;
		out.declarations.push(c);
	}
	return out;
}
