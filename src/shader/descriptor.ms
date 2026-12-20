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
} from "./ir";
import { robust } from "./robust";
import { shaderBytecodeFromBase64 } from "./dxbc";
import { irFromText } from "./irText";
import {
	GPUShaderBinding,
	GPUShaderModuleDescriptor,
} from "../webgpu/types.ms";
import { ShaderTarget, bindingSlots } from "./layout";
import { GlslTarget, printGlsl } from "./printGlsl";
import { printHlsl } from "./printHlsl";
import { printMsl } from "./printMsl";
import { printSpirv } from "./printSpirv";
import { printWgsl } from "./printWgsl";
import { Reflection, reflectCompute, reflectProgram } from "./reflect";
import { specialize, withoutUnread } from "./specialize";

export struct Offsets {
	structs: int32[];
	constants: int32;
	resources: int32[];
	ios: int32[];
	functions: int32;
	workgroups: int32;
}

export function shiftType(o: Offsets, t: ShaderType): void {
	if (t.kind == ShaderTypeKind.Struct) { t.structIndex = o.structs[t.structIndex]; }
	for (const e of t.element) { shiftType(o, e); }
}

export function shiftExpr(o: Offsets, e: ShaderExpr): void {
	shiftType(o, e.type);
	match (e.kind) {
		ExprKind.Constant => { e.index += o.constants; },
		ExprKind.Io => { e.index = o.ios[e.index]; },
		ExprKind.Resource | ExprKind.BlockMember => { e.index = o.resources[e.index]; },
		ExprKind.Call => { e.index += o.functions; },
		ExprKind.Workgroup => { e.index += o.workgroups; },
		_ => {},
	}
	for (const operand of e.operands) { shiftExpr(o, operand); }
}

export function shiftStmts(o: Offsets, stmts: ShaderStmt[]): void {
	for (const s of stmts) {
		shiftExpr(o, s.target);
		shiftExpr(o, s.expr);
		for (const list of [s.init, s.update, s.body, s.otherwise]) { shiftStmts(o, list); }
		for (const k of s.cases) {
			for (const label of k.labels) { shiftExpr(o, label); }
			shiftStmts(o, k.body);
		}
	}
}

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

export function targetName(target: ShaderTarget): string {
	return match (target) {
		ShaderTarget.Wgsl => "wgsl",
		ShaderTarget.Glsl300es => "glsl300es",
		ShaderTarget.Glsl430 => "glsl430",
		ShaderTarget.Hlsl5 => "hlsl5",
		ShaderTarget.Msl => "msl",
		ShaderTarget.Spirv => "spirv",
	};
}

struct TargetArm {
	language: string;
	target: ShaderTarget;
	anyOfAll: string[][];
}

// Android with no backend define carries Vulkan and GLES: each module holds the spirv and
// glsl300es arms and the backend the process chose reads its own.
export const TWO_BACKEND_CONDITION = "android && !voidVulkan && !voidGles3";

export function targetArms(): TargetArm[] {
	return [
		{ language: "spirv", target: ShaderTarget.Spirv, anyOfAll: [["voidVulkan"]] },
		{ language: "wgsl", target: ShaderTarget.Wgsl, anyOfAll: [["webgpu"]] },
		{
			language: "glsl300es",
			target: ShaderTarget.Glsl300es,
			anyOfAll: [["webgl2"], ["android"], ["linux", "voidGles3"]],
		},
		{ language: "metal_ios", target: ShaderTarget.Msl, anyOfAll: [["ios"]] },
		{ language: "metal_macos", target: ShaderTarget.Msl, anyOfAll: [["macos"]] },
		{ language: "glsl430", target: ShaderTarget.Glsl430, anyOfAll: [["voidGlCore"], ["linux"]] },
		{ language: "hlsl5", target: ShaderTarget.Hlsl5, anyOfAll: [["windows"]] },
	];
}

export function armCondition(a: TargetArm): string {
	return a.anyOfAll.map((all) => all.length == 1 ? all[0] : "(" + all.join(" && ") + ")")
		.join(" || ");
}

function entryPointOf(target: ShaderTarget): string {
	return target == ShaderTarget.Msl ? "main0" : "main";
}

function programEntries(m: ShaderModule): int32[] {
	let out: int32[] = [];
	for (let i = 0; i < m.entries.length; i++) { out.push(i); }
	return out;
}

export function stageSource(source: ShaderModule, entry: int32, target: ShaderTarget):
	Result<string, string> {
	const slots = try bindingSlots(source, programEntries(source), target);
	const m = robust(source);
	return match (target) {
		ShaderTarget.Hlsl5 => printHlsl(m, entry, slots),
		ShaderTarget.Wgsl => printWgsl(m, entry, slots),
		ShaderTarget.Glsl430 => printGlsl(m, entry, slots, GlslTarget.Glsl430),
		ShaderTarget.Glsl300es => printGlsl(m, entry, slots, GlslTarget.Glsl300es),
		ShaderTarget.Msl => printMsl(m, entry, slots),
		ShaderTarget.Spirv => Result.err("a SPIR-V stage is words, not text; use stageWords"),
	};
}

export function stageWords(m: ShaderModule, entry: int32): Result<uint32[], string> {
	const slots = try bindingSlots(m, programEntries(m), ShaderTarget.Spirv);
	return printSpirv(robust(m), entry, slots);
}

const BASE64_DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

function base64Of(bytes: int32[]): string {
	let out: string[] = [];
	for (let i = 0; i < bytes.length; i += 3) {
		const left = bytes.length - i;
		const b1 = left > 1 ? bytes[i + 1] : 0;
		const b2 = left > 2 ? bytes[i + 2] : 0;
		const chunk = bytes[i] * 65536 + b1 * 256 + b2;
		out.push(BASE64_DIGITS.charAt((chunk / 262144) % 64));
		out.push(BASE64_DIGITS.charAt((chunk / 4096) % 64));
		out.push(left > 1 ? BASE64_DIGITS.charAt((chunk / 64) % 64) : "=");
		out.push(left > 2 ? BASE64_DIGITS.charAt(chunk % 64) : "=");
	}
	return out.join("");
}

export function wordsBase64(words: uint32[]): string {
	let bytes: int32[] = [];
	for (const w of words) {
		bytes.push((w & 255) as int32);
		bytes.push(((w >> 8) & 255) as int32);
		bytes.push(((w >> 16) & 255) as int32);
		bytes.push(((w >> 24) & 255) as int32);
	}
	return base64Of(bytes);
}

export function bytesBase64(blob: Readonly<Span<uint8>>): string {
	let bytes: int32[] = [];
	for (let i = 0; i < blob.length; i++) { bytes.push(blob[i] as int32); }
	return base64Of(bytes);
}

export struct ProgramSource {
	reflection: Reflection;
	vertexCode: string;
	fragmentCode: string;
	computeCode: string;
	vertexWords: uint32[];
	fragmentWords: uint32[];
	computeWords: uint32[];
	entryPoint: string;
	refusal: string;
}

struct ProgramStage {
	code: string;
	words: uint32[];
}

function programStage(m: ShaderModule, entry: int32, target: ShaderTarget):
	Result<ProgramStage, string> {
	if (target == ShaderTarget.Spirv) {
		const words = stageWords(m, entry);
		if (!words.ok) { return Result.err(words.error); }
		return Result.ok({ code: "", words: words.value });
	}
	const code = stageSource(m, entry, target);
	if (!code.ok) { return Result.err(code.error); }
	return Result.ok({ code: code.value, words: [] });
}

function stageAt(stages: ProgramStage[], i: int32): ProgramStage {
	return i < stages.length ? stages[i] : { code: "", words: [] };
}

export function programSource(m: ShaderModule, target: ShaderTarget):
	Result<ProgramSource, string> {
	const compute = m.entries.length == 1;
	const reflection = compute ? try reflectCompute(m, 0, target) :
		try reflectProgram(m, 0, 1, target);
	let stages: ProgramStage[] = [];
	let refusal = "";
	for (let i = 0; i < (compute ? 1 : 2) && refusal == ""; i++) {
		const stage = programStage(m, i, target);
		if (stage.ok) { stages.push(stage.value); } else { refusal = stage.error; }
	}
	if (refusal != "") { stages = []; }
	const first = stageAt(stages, 0);
	const second = stageAt(stages, 1);
	const out: ProgramSource = {
		reflection: reflection,
		vertexCode: compute ? "" : first.code,
		fragmentCode: second.code,
		computeCode: compute ? first.code : "",
		vertexWords: compute ? [] : first.words,
		fragmentWords: second.words,
		computeWords: compute ? first.words : [],
		entryPoint: entryPointOf(target),
		refusal: refusal,
	};
	return Result.ok(out);
}

// A program that needs vertex storage has no GLSL ES 3.00 print: its bindings come from the GLSL
// 4.30 print and the refusal stays in `refusal`, with no code.
export function programSourceOrAbsent(m: ShaderModule, target: ShaderTarget,
	needsVertexStorage: boolean): Result<ProgramSource, string> {
	const fresh = programSource(m, target);
	if (fresh.ok) { return fresh; }
	if (!needsVertexStorage || target != ShaderTarget.Glsl300es ||
		!fresh.error.includes("no storage")) {
		return fresh;
	}
	const bindings = try programSource(m, ShaderTarget.Glsl430);
	return Result.ok({
		...bindings, vertexCode: "", fragmentCode: "", computeCode: "", vertexWords: [],
		fragmentWords: [], computeWords: [], refusal: fresh.error,
	});
}

export function quotedSource(text: string): string {
	let out = "\"";
	for (let i = 0; i < text.length; i++) {
		out += match (text[i]) {
			"\\" => "\\\\",
			"\"" => "\\\"",
			"\n" => "\\n",
			"\t" => "\\t",
			"\r" => "",
			_ => text[i],
		};
	}
	return out + "\"";
}

export struct BindingField {
	key: string;
	form: string;
	text: string;
	number: int32;
}

function numberField(key: string, value: int32): BindingField {
	return { key: key, form: "number", text: String(value), number: value };
}

function textField(key: string, value: string): BindingField {
	return { key: key, form: "text", text: value, number: 0 };
}

export function bindingFields(b: GPUShaderBinding): BindingField[] {
	const kind: string = b.kind ?? "";
	const sampleType: string = b.sampleType ?? "";
	const samplerType: string | null = b.samplerType;
	const bufferType: string = b.bufferType ?? "";
	const viewDimension: string = b.viewDimension ?? "";
	const storageAccess: string = b.storageAccess ?? "";
	const storageFormat: string | null = b.storageFormat;
	const name = b.nativeName;
	let out: BindingField[] = [
		numberField("group", b.group),
		numberField("binding", b.binding),
		textField("kind", kind),
		numberField("visibility", b.visibility),
		numberField("size", b.size),
	];
	const texture = kind == "texture";
	const storageTexture = kind == "storage-texture";
	if (texture && sampleType != "") { out.push(textField("sampleType", sampleType)); }
	if (samplerType != null) { out.push(textField("samplerType", samplerType)); }
	out.push(numberField("nativeSlot", b.nativeSlot));
	if (name !== null) { out.push(textField("nativeName", name)); }
	out.push(numberField("textureBinding", b.textureBinding));
	if (kind == "storage-buffer" && bufferType != "") { out.push(textField("bufferType", bufferType)); }
	if ((texture || storageTexture) && viewDimension != "" && viewDimension != "2d") {
		out.push(textField("viewDimension", viewDimension));
	}
	if (b.multisampled) { out.push({ key: "multisampled", form: "flag", text: "true", number: 0 }); }
	if (storageTexture && storageAccess != "") { out.push(textField("storageAccess", storageAccess)); }
	if (storageFormat != null) { out.push(textField("storageFormat", storageFormat)); }
	return out;
}

export function bindingSource(r: Reflection): string[] {
	return r.bindings.map((b) =>
		"{ " + bindingFields(b).map((f) =>
			f.key + ": " + (f.form == "text" ? quotedSource(f.text) : f.text)).join(", ") + " }");
}

export function attributeSource(r: Reflection): string[] {
	return r.attributes.map((a) => {
		const name = a.nativeName;
		const baseType = a.baseType;
		return "{ location: " + String(a.location) +
			(name !== null ? ", nativeName: " + quotedSource(name) : "") + ", semanticIndex: " +
			String(a.semanticIndex) + (baseType !== null ? ", baseType: " + quotedSource(baseType) : "") + " }";
	});
}

export function isComputeSource(s: ProgramSource): boolean {
	return s.computeCode != "" || s.computeWords.length > 0 || s.reflection.workgroupSize[0] > 0;
}

export function descriptorSource(
	name: string,
	s: ProgramSource,
	code: string[],
	bytecode: string[],
): string {
	const refused = s.refusal != "" ? "\t// " + s.refusal + "\n" : "";
	const stages = isComputeSource(s) ?
		"\t\t\tcomputeCode: " + code[0] + ",\n" +
		"\t\t\tcomputeEntryPoint: " + quotedSource(s.entryPoint) + ",\n" +
		"\t\t\tcomputeBytecode: " + bytecode[0] + ",\n" +
		"\t\t\tworkgroupSize: [" + s.reflection.workgroupSize.map((n) => String(n)).join(", ") +
		"],\n" :
		"\t\t\tvertexCode: " + code[0] + ",\n" +
		"\t\t\tvertexEntryPoint: " + quotedSource(s.entryPoint) + ",\n" +
		"\t\t\tvertexBytecode: " + bytecode[0] + ",\n" +
		"\t\t\tfragmentCode: " + code[1] + ",\n" +
		"\t\t\tfragmentEntryPoint: " + quotedSource(s.entryPoint) + ",\n" +
		"\t\t\tfragmentBytecode: " + bytecode[1] + ",\n" +
		(s.reflection.readsVertexIndex ? "\t\t\treadsVertexIndex: true,\n" : "") +
		(s.reflection.readsInstanceIndex ? "\t\t\treadsInstanceIndex: true,\n" : "");
	return refused + "\texport function " + name + "ShaderModule(): GPUShaderModuleDescriptor {\n" +
		"\t\treturn {\n" +
		"\t\t\tlabel: " + quotedSource(name) + ",\n" +
		stages +
		listSource("bindings", bindingSource(s.reflection)) +
		listSource("attributes", attributeSource(s.reflection)) +
		"\t\t};\n\t}\n";
}

function listSource(field: string, rows: string[]): string {
	if (rows.length == 0) { return "\t\t\t" + field + ": [],\n"; }
	return "\t\t\t" + field + ": [\n\t\t\t\t" + rows.join(",\n\t\t\t\t") + ",\n\t\t\t],\n";
}

// What the generated modules' `descriptorSource` writes as text, built as a value. SPIR-V is the
// one language whose printer gives bytecode; the others' text is compiled by the device.
export function shaderModuleDescriptor(name: string, s: ProgramSource): GPUShaderModuleDescriptor {
	let out: GPUShaderModuleDescriptor = { label: name };
	if (isComputeSource(s)) {
		out.computeCode = s.computeCode;
		out.computeEntryPoint = s.entryPoint;
		for (let i = 0; i < 3 && i < s.reflection.workgroupSize.length; i++) {
			out.workgroupSize[i] = s.reflection.workgroupSize[i];
		}
	} else {
		out.vertexCode = s.vertexCode;
		out.vertexEntryPoint = s.entryPoint;
		out.fragmentCode = s.fragmentCode;
		out.fragmentEntryPoint = s.entryPoint;
		if (s.vertexWords.length > 0) {
			out.vertexBytecode = shaderBytecodeFromBase64(wordsBase64(s.vertexWords));
			out.fragmentBytecode = shaderBytecodeFromBase64(wordsBase64(s.fragmentWords));
		}
		out.readsVertexIndex = s.reflection.readsVertexIndex;
		out.readsInstanceIndex = s.reflection.readsInstanceIndex;
	}
	for (let i = 0; i < s.reflection.bindings.length; i++) {
		out.bindings[i] = s.reflection.bindings[i];
	}
	for (let i = 0; i < s.reflection.attributes.length; i++) {
		out.attributes[i] = s.reflection.attributes[i];
	}
	return out;
}
