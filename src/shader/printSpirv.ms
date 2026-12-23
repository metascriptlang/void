import {
	Builtin,
	ScalarKind,
	ShaderEntry,
	ShaderExpr,
	ShaderModule,
	ShaderStage,
	ShaderType,
	ShaderTypeKind,
} from "./ir";
import { BindingSlot } from "./layout";
import { demotedDiscards } from "./demote";
import { printableEntry } from "./specialize";
import { Capability, Op, inst, stringWords } from "./printSpirv/instructions";
import { uint32Bits } from "./printSpirv/literals";
import { Spirv, fail, fresh, name, nullConstant, over, vectorTypeId } from "./printSpirv/spirv";
import { functionTypeId, typeId } from "./printSpirv/types";
import { emit, localVariable, typed } from "./printSpirv/code";
import { turnedPosition } from "./printSpirv/turn";
import { valueOf } from "./printSpirv/values";
import { stmts } from "./printSpirv/statements";
import {
	declareIos,
	declarePrivates,
	declareResource,
	declareWorkgroups,
	layouts,
} from "./printSpirv/declarations";

class EntryWords extends Spirv {
	value(e: ShaderExpr): int32 { return this.valueOf(e); }
}

function isHandle(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Texture || t.kind == ShaderTypeKind.Sampler ||
		t.kind == ShaderTypeKind.StorageTexture;
}

function emitFunction(this p: Spirv, index: int32): void {
	const f = p.module.functions[index];
	p.fn = f;
	p.body = [];
	p.vars = [];
	p.breaks = [];
	p.continues = [];
	p.terminated = false;
	for (const x of f.params.concat(f.locals)) {
		if (isHandle(x.type)) {
			p.fail("function '" + f.name + "': '" + x.name + "' holds a texture or sampler, " +
				"which is not printed yet");
			return;
		}
	}
	const result = p.typeId(f.result);
	const paramTypes = f.params.map((x) => p.typeId(x.type));
	const id = p.functionIds[index];
	let head: int32[] = [];
	inst(head, Op.Function, [result, id, 0, p.functionTypeId(result, paramTypes)]);
	let params: int32[] = [];
	for (const type of paramTypes) {
		const param = p.fresh();
		params.push(param);
		inst(head, Op.FunctionParameter, [type, param]);
	}
	const first = p.fresh();
	inst(head, Op.Label, [first]);
	p.block = first;
	p.localVars = f.locals.map((x) => p.localVariable(x.type));
	p.paramVars = f.params.map((x) => p.localVariable(x.type));
	p.name(id, f.name);
	for (let i: int32 = 0; i < f.params.length; i++) {
		p.name(p.paramVars[i], f.params[i].name);
		p.emit(Op.Store, [p.paramVars[i], params[i]]);
	}
	for (let i: int32 = 0; i < f.locals.length; i++) { p.name(p.localVars[i], f.locals[i].name); }
	p.stmts(f.body);
	if (!p.terminated) {
		if (f.result.kind == ShaderTypeKind.Void) {
			p.emit(Op.Return, []);
		} else {
			p.emit(Op.ReturnValue, [p.nullConstant(result)]);
		}
	}
	inst(p.body, Op.FunctionEnd, []);
	for (const w of head.concat(p.vars).concat(p.body)) { p.functionWords.push(w); }
}

function emitMain(this p: Spirv, e: ShaderEntry): void {
	const position = p.module.ios.findIndex((io) =>
		io.stage == e.stage && io.builtin == Builtin.Position) as int32;
	p.main = p.functionIds[e.functionIndex];
	if (position < 0 || p.ioVars[position] == 0) { return; }
	p.body = [];
	p.vars = [];
	p.terminated = false;
	p.main = p.fresh();
	const none = p.typeId(p.module.functions[e.functionIndex].result);
	const vec4 = p.vectorTypeId(ScalarKind.F32, 4);
	let head: int32[] = [];
	inst(head, Op.Function, [none, p.main, 0, p.functionTypeId(none, [])]);
	const first = p.fresh();
	inst(head, Op.Label, [first]);
	p.block = first;
	const store = p.ioVars[position];
	if (p.rawPosition != 0) {
		const raw = p.typed(Op.Load, vec4, [p.rawPosition]);
		p.emit(Op.Store, [store, p.turnedPosition(raw, true)]);
	}
	p.typed(Op.FunctionCall, none, [p.functionIds[e.functionIndex]]);
	if (p.rawPosition == 0) {
		const upright = p.typed(Op.Load, vec4, [store]);
		p.emit(Op.Store, [store, p.turnedPosition(upright, false)]);
	}
	p.emit(Op.Return, []);
	inst(p.body, Op.FunctionEnd, []);
	for (const w of head.concat(p.body)) { p.functionWords.push(w); }
}

function executionModel(stage: ShaderStage): int32 {
	return match (stage) {
		ShaderStage.Vertex => 0,
		ShaderStage.Fragment => 4,
		ShaderStage.Compute => 5,
	};
}

function assembled(this p: Spirv, e: ShaderEntry, interfaces: int32[]): uint32[] {
	let words: int32[] = [119734787, 66304, 0, p.bound, 0];
	inst(words, Op.Capability, [Capability.Shader as int32]);
	for (const c of p.capabilities) { inst(words, Op.Capability, [c as int32]); }
	inst(words, Op.ExtInstImport, [p.glsl].concat(stringWords("GLSL.std.450")));
	inst(words, Op.MemoryModel, [0, 1]);
	const entry = p.main;
	inst(words, Op.EntryPoint, [executionModel(e.stage), entry].concat(stringWords("main"))
		.concat(interfaces));
	if (e.stage == ShaderStage.Fragment) {
		inst(words, Op.ExecutionMode, [entry, 7]);
		if (p.depthReplacing) { inst(words, Op.ExecutionMode, [entry, 12]); }
	}
	if (e.stage == ShaderStage.Compute) {
		inst(words, Op.ExecutionMode, [entry, 17].concat(e.workgroupSize));
	}
	for (const section of [p.names, p.annotations, p.globals, p.functionWords]) {
		for (const w of section) { words.push(w); }
	}
	return words.map((w) => uint32Bits(w));
}

export function printSpirv(source: ShaderModule, entry: int32, bindings: BindingSlot[]):
	Result<uint32[], string> {
	const demoted = demotedDiscards(source, entry);
	if (!demoted.ok) { return Result.err("printSpirv: " + demoted.error); }
	const m = demoted.value;
	const printable = printableEntry(m, entry);
	if (!printable.ok) { return Result.err("printSpirv: " + printable.error); }
	const reads = printable.value;
	for (const index of reads.resources) {
		if (!bindings.some((s) => s.resource == index)) {
			return Result.err("printSpirv: resource '" + m.resources[index].name +
				"' has no binding slot");
		}
	}
	const e = m.entries[entry];
	let p = new EntryWords();
	p.over(m, e.stage);
	p.layouts(reads);
	const interfaces = p.declareIos();
	for (const index of reads.resources) {
		p.declareResource(index, bindings.filter((s) => s.resource == index)[0]);
	}
	p.declareWorkgroups(reads);
	p.declarePrivates(reads);
	let functions = reads.functions.map((i) => i);
	if (!functions.includes(e.functionIndex)) { functions.push(e.functionIndex); }
	for (const i of functions) { p.functionIds[i] = p.fresh(); }
	for (const i of functions) {
		if (p.error == "") { p.emitFunction(i); }
	}
	if (p.error == "") { p.emitMain(e); }
	if (p.error != "") { return Result.err(p.error); }
	return Result.ok(p.assembled(e, interfaces));
}
