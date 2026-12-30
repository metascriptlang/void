import {
	AssignOp,
	Builtin,
	IoDirection,
	ResourceKind,
	ScalarKind,
	ShaderCase,
	ShaderEntry,
	ShaderExpr,
	ShaderModule,
	ShaderStmt,
	ShaderTypeKind,
	StmtKind,
	frexpResultType,
	isUniformLoad,
	modfResultType,
	structType,
} from "./ir";
import { BindingSlot } from "./layout";
import { functionOrder, hasCallOrEffect, ioLocation, structOrder } from "./irWalk";
import { splitHelperName, splitStructName } from "./spelling";
import { Reads, printableEntry } from "./specialize";
import { GPU_MSL_LENGTHS_SLOT } from "../webgpu/types.ms";
import { isNone, isScalarKind } from "./print/shaderPrinter";
import { mslReservedWords } from "./printMsl/reservedWords";
import { FORCE_INLINE, exchangeText, recordText, splitText } from "./printMsl/helpers";
import { MslPrinter, Threaded, THREADGROUP_BARRIER } from "./printMsl/mslPrinter";
import { hostLayouts } from "./printMsl/hostLayout";
import { resourceParam, threadedArgs, threadedOf, threadedParams } from "./printMsl/threads";
import { expressionText, placeText } from "./printMsl/expressions";
import { StageInterface, bindingAttribute, stageInterface, stageKeyword } from "./printMsl/stageInterface";

class EntryPrinter extends MslPrinter {
	expr(e: ShaderExpr): string { return this.expressionText(e); }

	letText(s: ShaderStmt): string {
		return this.declaration(this.fn.locals[s.local].type, this.locals[s.local]) + " = " +
			(isNone(s.expr) ? "{}" : this.initializer(s.expr));
	}

	assignment(s: ShaderStmt): string {
		const target = this.placeText(s.target);
		if (s.target.type.kind == ShaderTypeKind.Array) {
			return this.fail("an assignment of a whole array");
		}
		if (s.assign != AssignOp.Mod || !isScalarKind(s.target.type, ScalarKind.F32)) {
			return this.compound(target, s);
		}
		if (hasCallOrEffect(s.target)) {
			return this.fail("'%=' on a target that calls a function");
		}
		return target + " = fmod(" + target + ", " + this.expr(s.expr) + ")";
	}

	arms(cases: ShaderCase[]): void {
		for (const arm of cases) {
			let labels = arm.labels.map((l) => "case " + this.expr(l) + ":");
			if (arm.isDefault || arm.labels.length == 0) { labels.push("default:"); }
			this.open(labels.join(" "));
			this.statements(arm.body);
			this.emit("break;");
			this.close();
		}
	}

	statement(s: ShaderStmt): void {
		if (s.kind == StmtKind.Let && isUniformLoad(s.expr)) {
			this.fencedLoad(s, THREADGROUP_BARRIER);
			return;
		}
		super.statement(s);
	}
}

function claimNames(this p: EntryPrinter): void {
	let fixed = ["main0", "main0_in", "main0_out", "in", "out", "AtomicExchangeI32",
		"AtomicExchangeU32", "atomicCompareExchangeWeakI32", "atomicCompareExchangeWeakU32"];
	for (let rows = 1; rows <= 4; rows++) {
		for (const t of [modfResultType(rows as int32), frexpResultType(rows as int32)]) {
			fixed.push(splitStructName(t));
			fixed.push(splitHelperName(t));
		}
	}
	p.claimDeclarations(fixed);
	p.lengths = p.claim(p.globals, "bufferLengths");
}

function functionText(this p: EntryPrinter, index: int32): string {
	const f = p.module.functions[index];
	p.enter(f);
	if (f.result.kind == ShaderTypeKind.Array) {
		return p.fail("function '" + f.name + "' returns an array");
	}
	if (f.params.some((x) => x.type.kind == ShaderTypeKind.Array)) {
		return p.fail("function '" + f.name + "' takes an array, which MSL passes by pointer");
	}
	const params = f.params.map((x, i) => p.declaration(x.type, p.params[i]))
		.concat(p.threadedParams(index));
	const body = p.bodyText(f.body);
	return FORCE_INLINE + " " + p.typeName(f.result) + " " + p.functionNames[index] + "(" +
		params.join(", ") + ") {\n" + body + "}";
}

function structsInOrder(this p: EntryPrinter, reads: Reads): int32[] {
	let reached = reads.structs.map((n) => n);
	reached.sort((a, b) => a - b);
	let order: int32[] = [];
	for (const i of reached) { structOrder(p.module, structType(i), order); }
	for (const io of p.module.ios) {
		if (io.stage == p.stage) { structOrder(p.module, io.type, order); }
	}
	return order;
}

function resourceParams(this p: EntryPrinter, reads: Reads, bindings: BindingSlot[]): string[] {
	let declared: int32[] = [];
	let params: string[] = [];
	for (const s of bindings) {
		if (reads.resources.includes(s.resource) && !declared.includes(s.resource)) {
			declared.push(s.resource);
			params.push(p.resourceParam(s.resource) + " " +
				bindingAttribute(p.module.resources[s.resource].kind, s.nativeSlot));
		}
	}
	return params;
}

function structDeclaration(this p: EntryPrinter, index: int32, align: int32): string {
	const members = p.module.structs[index].members.map((f, k) =>
		(p.packed[index][k] ? "packed_" : "") + p.declaration(f.type, p.fieldNames[index][k]));
	return recordText((align > 0 ? "alignas(" + String(align) + ") " : "") + p.structNames[index],
		members);
}

function constantDeclarations(this p: EntryPrinter, reads: Reads): string[] {
	const constants = p.module.constants;
	let texts: string[] = [];
	for (let i = 0; i < constants.length; i++) {
		if (!reads.constants.includes(i)) { continue; }
		texts.push("constant " + p.declaration(constants[i].type, p.constantNames[i]) + " = " +
			p.initializer(constants[i].value) + ";");
	}
	return texts;
}

function mainText(
	this p: EntryPrinter,
	entry: ShaderEntry,
	params: string[],
	writes: boolean,
	reads: Reads,
): string {
	const shared = reads.workgroups.map((w) => "  threadgroup " +
		p.declaration(p.module.workgroups[w].type, p.workgroupNames[w]) + ";\n").join("");
	const call = shared + "  " + p.functionNames[entry.functionIndex] + "(" +
		p.threadedArgs(entry.functionIndex).join(", ") + ");\n";
	return stageKeyword(entry.stage) + (writes ? " main0_out" : " void") + " main0(" +
		params.join(", ") + ") {\n" +
		(writes ? "  main0_out out = {};\n" + call + "  return out;\n" : call) + "}";
}

class PreparedEntry {
	printer: EntryPrinter;
	entry: ShaderEntry;
	reads: Reads;
	declarations: string[] = [];
	stage: StageInterface;

	constructor(printer: EntryPrinter, entry: ShaderEntry, reads: Reads, stage: StageInterface) {
		this.printer = printer;
		this.entry = entry;
		this.reads = reads;
		this.stage = stage;
	}
}

// Everything of an entry's MSL but the entry function itself.
function preparedEntry(m: ShaderModule, entry: int32, bindings: BindingSlot[]):
	Result<PreparedEntry, string> {
	const printable = printableEntry(m, entry);
	if (!printable.ok) { return Result.err("printMsl: " + printable.error); }
	const reads = printable.value;
	for (const index of reads.resources) {
		const slots = bindings.filter((s) => s.resource == index);
		if (slots.length == 0 || slots[0].nativeSlot < 0) {
			return Result.err("printMsl: resource '" + m.resources[index].name +
				"' has no MSL slot");
		}
	}
	const layouts = hostLayouts(m, reads.resources);
	if (!layouts.ok) { return Result.err("printMsl: " + layouts.error); }
	const e = m.entries[entry];

	let p = new EntryPrinter();
	p.over(m, e.stage);
	p.reserved = mslReservedWords();
	p.packed = layouts.value.packed;
	p.claimNames();
	p.slots = m.resources.map((_r) => -1);
	for (const s of bindings) { p.slots[s.resource] = s.nativeSlot; }
	p.threaded = m.functions.map((_f) => new Threaded());
	for (const i of reads.functions) { p.threaded[i] = p.threadedOf(i); }

	let order: int32[] = [];
	functionOrder(m, e.functionIndex, [], order);
	const functions = order.map((i) => p.functionText(i));
	const prepared = new PreparedEntry(p, e, reads, p.stageInterface());
	const stage = prepared.stage;
	let decls = prepared.declarations;
	for (const i of p.structsInOrder(reads)) {
		decls.push(p.structDeclaration(i, layouts.value.aligns[i]));
	}
	for (const text of p.constantDeclarations(reads)) { decls.push(text); }
	if (stage.inputs.length > 0) { decls.push(recordText("main0_in", stage.inputs)); }
	if (stage.outputs.length > 0) { decls.push(recordText("main0_out", stage.outputs)); }
	for (const text of p.matrixHelpers()) { decls.push(text); }
	for (let slot = 0; slot < 2; slot++) {
		if (p.exchanges[slot]) { decls.push(exchangeText(slot as int32)); }
	}
	for (const t of p.splits) {
		const [half, other] = p.splitTypes(t);
		decls.push(splitText(t, half, other));
	}
	for (const text of functions) { decls.push(text); }
	return Result.ok(prepared);
}

// The workgroup size of a compute entry is no MSL attribute: the host passes it to
// dispatchThreadgroups, from the reflection's workgroupSize.
export function printMsl(m: ShaderModule, entry: int32, bindings: BindingSlot[]):
	Result<string, string> {
	const made = preparedEntry(m, entry, bindings);
	if (!made.ok) { return Result.err(made.error); }
	const prepared = made.value;
	const p = prepared.printer;
	const e = prepared.entry;
	const stage = prepared.stage;
	const stageIn: string[] = stage.inputs.length > 0 ? ["main0_in in [[stage_in]]"] : [];
	const lengths: string[] = p.threaded[e.functionIndex].lengths ?
		["constant uint* " + p.lengths + " [[buffer(" + String(GPU_MSL_LENGTHS_SLOT) + ")]]"] : [];
	const params = stageIn.concat(stage.params).concat(p.resourceParams(prepared.reads, bindings))
		.concat(lengths);
	const decls = ["#include <metal_stdlib>\n\nusing namespace metal;"]
		.concat(prepared.declarations)
		.concat([p.mainText(e, params, stage.outputs.length > 0, prepared.reads)]);
	if (p.error != "") { return Result.err(p.error); }
	return Result.ok(decls.join("\n\n") + "\n");
}

export struct MslValue {
	name: string;
	type: string;
	// The first of its shader's locations it fills, or -1 for a builtin.
	location: int32;
	builtin: Builtin;
	rows: int32;
}

export struct MslResource {
	name: string;
	type: string;
	kind: ResourceKind;
	binding: int32;
}

// An entry for a host that owns the stage function and calls into it: `call` runs the entry over a
// `main0_in in`, a `main0_out out` and its resources under their own names.
export struct MslBody {
	declarations: string;
	call: string;
	inputs: MslValue[];
	outputs: MslValue[];
	resources: MslResource[];
}

export function printMslBody(m: ShaderModule, entry: int32, bindings: BindingSlot[]):
	Result<MslBody, string> {
	const made = preparedEntry(m, entry, bindings);
	if (!made.ok) { return Result.err(made.error); }
	const prepared = made.value;
	const p = prepared.printer;
	const e = prepared.entry;
	let body: MslBody = {
		declarations: prepared.declarations.join("\n\n"),
		call: p.functionNames[e.functionIndex] + "(" +
			p.threadedArgs(e.functionIndex).join(", ") + ");",
		inputs: [],
		outputs: [],
		resources: [],
	};
	let ordinals = [0, 0];
	for (let i = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage != p.stage) { continue; }
		const side = io.direction == IoDirection.In ? 0 : 1;
		const value: MslValue = {
			name: p.ioNames[i],
			type: p.typeName(io.type),
			location: io.builtin == Builtin.None ? ioLocation(io, ordinals[side]) : -1,
			builtin: io.builtin,
			rows: io.type.kind == ShaderTypeKind.Vector ? io.type.rows : 1,
		};
		if (io.builtin == Builtin.None) { ordinals[side] += 1; }
		if (side == 0) { body.inputs.push(value); } else { body.outputs.push(value); }
	}
	for (const index of prepared.reads.resources) {
		const r = m.resources[index];
		body.resources.push({
			name: p.resourceNames[index], type: p.typeName(r.type), kind: r.kind, binding: r.binding,
		});
	}
	body.resources.sort((a, b) => a.binding - b.binding);
	if (p.error != "") { return Result.err(p.error); }
	return Result.ok(body);
}
