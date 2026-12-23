import { Offsets, shiftExpr, shiftFunction, shiftType } from "../descriptor/offsets";
import {
	DeclarationKind,
	ExprKind,
	ShaderExpr,
	ShaderFunction,
	ShaderModule,
	sameShaderType,
} from "../ir";
import { stmtExprs } from "../irWalk";
import { irText } from "../irText";
import { suffixed } from "../names";

function sameMembers(into: ShaderModule, held: int32, from: ShaderModule, s: int32): boolean {
	const a = into.structs[held].members;
	const b = from.structs[s].members;
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (a[i].name != b[i].name || !sameShaderType(a[i].type, b[i].type)) { return false; }
	}
	return true;
}

function functionIdentity(f: ShaderFunction): string {
	let alone = new ShaderModule();
	alone.functions = [f];
	return irText(alone);
}

function mapCalls(e: ShaderExpr, functions: int32[]): void {
	if (e.kind == ExprKind.Call) { e.index = functions[e.index]; }
	for (const o of e.operands) { mapCalls(o, functions); }
}

function mergeStructs(into: ShaderModule, from: ShaderModule, o: Offsets, effect: string):
	Result<void, string> {
	for (let i = 0; i < from.structs.length; i++) {
		const s = from.structs[i];
		for (const f of s.members) { shiftType(o, f.type); }
		const held = into.structs.findIndex((h) => h.name == s.name);
		if (held < 0) {
			o.structs.push(into.structs.length as int32);
			into.structs.push(s);
			continue;
		}
		if (!sameMembers(into, held as int32, from, i as int32)) {
			return Result.err("link: effect '" + effect + "' declares struct '" + s.name +
				"' with other members than the linked module's '" + s.name + "'");
		}
		o.structs.push(held as int32);
	}
	return Result.ok(null);
}

function mergeConstants(into: ShaderModule, from: ShaderModule, o: Offsets): void {
	for (const c of from.constants) {
		shiftType(o, c.type);
		shiftExpr(o, c.value);
		c.name = suffixed(c.name, into.constants.map((k) => k.name));
		into.constants.push(c);
	}
}

function mergeResources(into: ShaderModule, from: ShaderModule, o: Offsets, effect: string):
	Result<void, string> {
	for (const r of from.resources) {
		shiftType(o, r.type);
		const held = into.resources.findIndex((h) => h.name == r.name);
		if (held < 0) {
			o.resources.push(into.resources.length as int32);
			into.resources.push(r);
			continue;
		}
		const h = into.resources[held];
		if (h.kind != r.kind || !sameShaderType(h.type, r.type)) {
			return Result.err("link: effect '" + effect + "' declares resource '" + r.name +
				"' with another kind or type than the linked module's '" + r.name + "'");
		}
		o.resources.push(held as int32);
	}
	return Result.ok(null);
}

function mergeFunctions(into: ShaderModule, from: ShaderModule, o: Offsets): int32[] {
	let placed: int32[] = [];
	for (const f of from.functions) {
		shiftFunction(o, f);
		stmtExprs(f.body, (e) => mapCalls(e, placed));
		const text = functionIdentity(f);
		const held = into.functions.findIndex((g) => g.name == f.name &&
			functionIdentity(g) == text);
		if (held >= 0) {
			placed.push(held as int32);
			continue;
		}
		placed.push(into.functions.length as int32);
		f.name = suffixed(f.name, into.functions.map((g) => g.name));
		into.functions.push(f);
	}
	return placed;
}

export function merge(into: ShaderModule, from: ShaderModule, effect: string):
	Result<int32, string> {
	const o: Offsets = {
		structs: [],
		constants: into.constants.length as int32,
		resources: [],
		ios: [],
		functions: 0,
		workgroups: into.workgroups.length as int32,
	};
	const structsBefore = into.structs.length as int32;
	const functionsBefore = into.functions.length as int32;
	try mergeStructs(into, from, o, effect);
	mergeConstants(into, from, o);
	try mergeResources(into, from, o, effect);
	const functions = mergeFunctions(into, from, o);
	for (const d of from.declarations) {
		if (d.kind == DeclarationKind.Struct) {
			if (o.structs[d.index] < structsBefore) { continue; }
			d.index = o.structs[d.index];
		} else if (d.kind == DeclarationKind.Constant) {
			d.index += o.constants;
		} else {
			if (functions[d.index] < functionsBefore) { continue; }
			d.index = functions[d.index];
		}
		into.declarations.push(d);
	}
	return Result.ok(functions[functions.length - 1]);
}
