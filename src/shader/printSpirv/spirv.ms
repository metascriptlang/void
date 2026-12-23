import { ScalarKind, ShaderExpr, ShaderFunction, ShaderModule, ShaderStage } from "../ir";
import { Capability, Decoration, Op, StorageClass, inst, stringWords } from "./instructions";

export abstract class Spirv {
	module: ShaderModule = new ShaderModule();
	stage: ShaderStage = ShaderStage.Vertex;
	error: string = "";
	bound: int32 = 1;
	glsl: int32 = 0;
	capabilities: Capability[] = [];
	depthReplacing: boolean = false;
	turnVar: int32 = 0;
	rawPosition: int32 = 0;
	main: int32 = 0;
	names: int32[] = [];
	annotations: int32[] = [];
	globals: int32[] = [];
	functionWords: int32[] = [];
	keyNames: string[] = [];
	keyIds: int32[] = [];
	constantIds: int32[] = [];
	compositeIds: int32[] = [];
	compositeParts: int32[][] = [];
	structRules: int32[] = [];
	structOffsets: int32[][] = [];
	structSizes: int32[] = [];
	structSlots: int32[][] = [];
	resourceVars: int32[] = [];
	ioVars: int32[] = [];
	workgroupVars: int32[] = [];
	privateVars: int32[] = [];
	functionIds: int32[] = [];
	constantValues: int32[] = [];
	constantOwner: string = "";
	fn: ShaderFunction = new ShaderFunction();
	localVars: int32[] = [];
	paramVars: int32[] = [];
	vars: int32[] = [];
	body: int32[] = [];
	block: int32 = 0;
	terminated: boolean = false;
	breaks: int32[] = [];
	continues: int32[] = [];

	abstract value(e: ShaderExpr): int32;
}

export function fail(this p: Spirv, what: string): int32 {
	if (p.error == "") { p.error = "printSpirv: " + what; }
	return 0;
}

export function fresh(this p: Spirv): int32 {
	const id = p.bound;
	p.bound++;
	return id;
}

export function need(this p: Spirv, capability: Capability): void {
	if (!p.capabilities.includes(capability)) { p.capabilities.push(capability); }
}

export function cached(this p: Spirv, key: string): int32 {
	const at = p.keyNames.indexOf(key);
	return at < 0 ? 0 : p.keyIds[at];
}

export function remember(this p: Spirv, key: string, id: int32): void {
	p.keyNames.push(key);
	p.keyIds.push(id);
}

export function declared(this p: Spirv, key: string, opcode: Op, operands: int32[]): int32 {
	const held = p.cached(key);
	if (held != 0) { return held; }
	const id = p.fresh();
	inst(p.globals, opcode, [id].concat(operands));
	p.remember(key, id);
	return id;
}

export function name(this p: Spirv, id: int32, text: string): void {
	inst(p.names, Op.Name, [id].concat(stringWords(text)));
}

export function decorate(
	this p: Spirv,
	id: int32,
	decoration: Decoration,
	operands: int32[],
): void {
	inst(p.annotations, Op.Decorate, [id, decoration as int32].concat(operands));
}

export function memberDecorate(
	this p: Spirv,
	id: int32,
	member: int32,
	decoration: Decoration,
	operands: int32[],
): void {
	inst(p.annotations, Op.MemberDecorate, [id, member, decoration as int32].concat(operands));
}

export function scalarTypeId(this p: Spirv, s: ScalarKind): int32 {
	return match (s) {
		ScalarKind.F32 => p.declared("f32", Op.TypeFloat, [32]),
		ScalarKind.I32 => p.declared("i32", Op.TypeInt, [32, 1]),
		ScalarKind.U32 => p.declared("u32", Op.TypeInt, [32, 0]),
		ScalarKind.Bool => p.declared("bool", Op.TypeBool, []),
	};
}

export function vectorTypeId(this p: Spirv, s: ScalarKind, rows: int32): int32 {
	const component = p.scalarTypeId(s);
	return p.declared("v" + String(component) + "x" + String(rows), Op.TypeVector,
		[component, rows]);
}

export function matrixTypeId(this p: Spirv, columns: int32, rows: int32): int32 {
	const column = p.vectorTypeId(ScalarKind.F32, rows);
	return p.declared("m" + String(column) + "x" + String(columns), Op.TypeMatrix,
		[column, columns]);
}

export function pointerTypeId(this p: Spirv, storage: StorageClass, type: int32): int32 {
	return p.declared("p" + String(storage as int32) + ":" + String(type), Op.TypePointer,
		[storage as int32, type]);
}

export function constant(
	this p: Spirv,
	key: string,
	opcode: Op,
	type: int32,
	operands: int32[],
): int32 {
	const held = p.cached(key);
	if (held != 0) { return held; }
	const id = p.fresh();
	inst(p.globals, opcode, [type, id].concat(operands));
	p.remember(key, id);
	p.constantIds.push(id);
	return id;
}

export function wordConstant(this p: Spirv, type: int32, word: int32): int32 {
	return p.constant("c" + String(type) + ":" + String(word), Op.Constant, type, [word]);
}

export function nullConstant(this p: Spirv, type: int32): int32 {
	return p.constant("n" + String(type), Op.ConstantNull, type, []);
}

export function intConstant(this p: Spirv, s: ScalarKind, n: int32): int32 {
	return p.wordConstant(p.scalarTypeId(s), n);
}

export function variable(
	this p: Spirv,
	out: int32[],
	id: int32,
	storage: StorageClass,
	type: int32,
	zeroed: boolean,
): void {
	const pointer = p.pointerTypeId(storage, type);
	const held = storage as int32;
	inst(out, Op.Variable, zeroed ? [pointer, id, held, p.nullConstant(type)] :
		[pointer, id, held]);
}

export function over(this p: Spirv, m: ShaderModule, stage: ShaderStage): void {
	p.module = m;
	p.stage = stage;
	p.glsl = p.fresh();
	p.structRules = m.structs.map((): int32 => 0);
	p.structOffsets = m.structs.map((): int32[] => []);
	p.structSizes = m.structs.map((): int32 => 0);
	p.structSlots = m.structs.map((): int32[] => []);
	p.resourceVars = m.resources.map((): int32 => 0);
	p.ioVars = m.ios.map((): int32 => 0);
	p.workgroupVars = m.workgroups.map((): int32 => 0);
	p.privateVars = m.privates.map((): int32 => 0);
	p.functionIds = m.functions.map((): int32 => 0);
	p.constantValues = m.constants.map((): int32 => 0);
}
