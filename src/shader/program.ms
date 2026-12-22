import {
	DeclKind,
	Node,
	NodeKind,
	TypeKind,
	bindSym,
	createNodeAt,
	define,
	getType,
	getTypeImpl,
	sameType,
	stringValue,
	typeKind,
	warning,
} from "std/meta";
import { glslComputeIr, glslIr, glslLinkedIr, glslSegmentIr } from "./emit";
import {
	bindingFields,
	bytesBase64,
	computeModule,
	isComputeSource,
	programSource,
	targetArms,
	wordsBase64,
} from "./descriptor";
import { readPublished } from "./cacheScratch";
import { dxbcStage, findFxc } from "./dxbcCache";
import { shaderBytecodeFromBase64 } from "./dxbc";
import { metalFlags, metallibStage } from "./metallibCache";
import { ShaderTarget } from "./layout";
import { addedSlots, linkedProgram } from "./link";
import { ResourceKind, ShaderModule } from "./ir";
import { reflectProgram } from "./reflect";
import { Vec2f, Vec2i, Vec2u, Vec3f, Vec3i, Vec3u, Vec4f, Vec4i, Vec4u } from "./std";
import {
	GPUShaderModuleDescriptor,
	UNLIMITED_UNIFORM_BYTES,
	shaderBindingsRefusal,
} from "../webgpu/types.ms";
import { DoorLayout, doorRegisterLayouts, doorRegisterPrograms } from "../gpu/doorGpu.ms";
import { registerComputePrograms } from "../gpu/doorCompute.ms";
import { runningVulkan } from "../webgpu/running.ms";

export function shaderModuleOf(descriptor: GPUShaderModuleDescriptor): GPUShaderModuleDescriptor {
	return descriptor;
}

// A material module and the slots its link gave the textures and samplers its segments add, in
// the order the segments declare them; -1 for one the program does not read. A module built while
// msc compiles a two-backend Android build also holds its SPIR-V twin, read once a backend runs.
export struct SegmentModule {
	module: GPUShaderModuleDescriptor;
	views: Vec<int32>;
	samplers: Vec<int32>;
	vulkanModule: GPUShaderModuleDescriptor | null;
}

export function segmentModuleOf(
	module: GPUShaderModuleDescriptor,
	views: Vec<int32>,
	samplers: Vec<int32>,
): SegmentModule {
	return { module: module, views: views, samplers: samplers, vulkanModule: null };
}

export function segmentModuleEither(
	vulkan: GPUShaderModuleDescriptor,
	gles: GPUShaderModuleDescriptor,
	views: Vec<int32>,
	samplers: Vec<int32>,
): SegmentModule {
	return { module: gles, views: views, samplers: samplers, vulkanModule: vulkan };
}

export function runningModule(this m: SegmentModule): GPUShaderModuleDescriptor {
	const vulkan = m.vulkanModule;
	return vulkan !== null && runningVulkan() ? vulkan : m.module;
}

export function shaderProgramRegister(
	descriptor: GPUShaderModuleDescriptor,
	layout: DoorLayout,
): int32 {
	const layoutId = doorRegisterLayouts([layout]);
	return doorRegisterPrograms(
		(index: int32): GPUShaderModuleDescriptor => descriptor,
		[layoutId],
	);
}

export function shaderComputeRegister(descriptor: GPUShaderModuleDescriptor): int32 {
	return registerComputePrograms((index: int32): GPUShaderModuleDescriptor => descriptor, 1);
}

export function shaderModuleEither(
	vulkan: GPUShaderModuleDescriptor,
	gles: GPUShaderModuleDescriptor,
): GPUShaderModuleDescriptor {
	return runningVulkan() ? vulkan : gles;
}

export function shaderProgramRegisterEither(
	vulkan: GPUShaderModuleDescriptor,
	gles: GPUShaderModuleDescriptor,
	layout: DoorLayout,
): int32 {
	const layoutId = doorRegisterLayouts([layout]);
	return doorRegisterPrograms(
		(index: int32): GPUShaderModuleDescriptor => shaderModuleEither(vulkan, gles),
		[layoutId],
	);
}

export function shaderComputeRegisterEither(
	vulkan: GPUShaderModuleDescriptor,
	gles: GPUShaderModuleDescriptor,
): int32 {
	return registerComputePrograms(
		(index: int32): GPUShaderModuleDescriptor => shaderModuleEither(vulkan, gles), 1);
}

class StageBlob {
	path: string = "";
	missing: string = "";
	error: string = "";
}

function dxbcProfile(stage: string): string {
	if (stage == "vertex") { return "vs_5_0"; }
	if (stage == "fragment") { return "ps_5_0"; }
	if (stage == "compute") { return "cs_5_0"; }
	console.error("no DXBC profile for the " + stage + " stage");
	unreachable;
}

// The tracked blobs sit in shaders/ and the ones a build compiles in out/shaders/, both under the
// directory msc runs in; an empty path with an empty `missing` is a language with no bytecode.
export function stageBlob(
	language: string,
	stage: string,
	code: string,
	entry: string,
	fxc: string,
): StageBlob {
	const blob = new StageBlob();
	if (language == "hlsl5") {
		const found = dxbcStage("shaders/dxbc", "out/shaders/dxbc",
			fxc, dxbcProfile(stage), entry, code);
		blob.path = found.path;
		blob.error = found.error;
		if (found.path == "" && found.error == "") { blob.missing = "fxc"; }
	} else if (metalFlags(language).length > 0) {
		const found = metallibStage("shaders/metallib", "out/shaders/metallib", language, entry, code);
		blob.path = found.path;
		blob.error = found.error;
		blob.missing = found.missing;
	}
	return blob;
}

export macro oneProgram(product: Node, entry: Node): Node {
	const named = stringValue(product);
	function refuseFeatures(fields: Node | null): void {
		if (fields == null || fields.kind != NodeKind.TypeObject) { return; }
		for (let f = 0; f < fields.typExprFieldNames.length; f++) {
			for (const d of fields.typExprFieldDecorators[f]) {
				if (d.macroName == "feature") {
					error(named + " builds one program, so '" + fields.typExprFieldNames[f] +
						"' cannot be @feature; a program family is a row of " +
						"src/void3d/programKeys.txt", d);
				}
			}
		}
	}
	const signature = getType(entry);
	if (signature == null || signature.kind != NodeKind.TypeFunction) {
		error(named + ": this is not a shader entry", entry);
	}
	for (const t of signature.typExprParams) { refuseFeatures(getTypeImpl(t)); }
	refuseFeatures(getTypeImpl(signature.typExprReturn));
	return product;
}

export macro vertexFormats(vertex: Node, fragment: Node): Node {
	function formatOf(t: Node, at: Node): string {
		const kind = typeKind(t);
		if (kind == TypeKind.Float32) { return "float32 4"; }
		const impl = getTypeImpl(t);
		if (sameType(impl, getTypeImpl(Vec2f))) { return "float32x2 8"; }
		if (sameType(impl, getTypeImpl(Vec3f))) { return "float32x3 12"; }
		if (sameType(impl, getTypeImpl(Vec4f))) { return "float32x4 16"; }
		if (kind == TypeKind.Uint32) { return "uint32 4"; }
		const integer = kind == TypeKind.Int32 ||
			sameType(impl, getTypeImpl(Vec2i)) || sameType(impl, getTypeImpl(Vec3i)) ||
			sameType(impl, getTypeImpl(Vec4i)) || sameType(impl, getTypeImpl(Vec2u)) ||
			sameType(impl, getTypeImpl(Vec3u)) || sameType(impl, getTypeImpl(Vec4u));
		if (integer) {
			error("shaderProgram: an int32 or integer vector vertex attribute has no door vertex " +
				"format (src/gpu/doorGpu.ms formatBytes); take uint32, float32 or a ./std float vector", at);
		}
		error("shaderProgram: a vertex attribute is uint32, float32 or a ./std float vector of it", at);
	}

	const signature = getType(vertex);
	let text = "";
	for (const t of signature.typExprParams) {
		const fields = getTypeImpl(t);
		if (fields == null || fields.kind != NodeKind.TypeObject) { continue; }
		let bindings = false;
		for (const decorators of fields.typExprFieldDecorators) {
			for (const d of decorators) {
				if (d.macroName == "binding") { bindings = true; }
			}
		}
		if (bindings) { continue; }
		for (let f = 0; f < fields.typExprFieldNames.length; f++) {
			let builtin = false;
			for (const d of fields.typExprFieldDecorators[f]) {
				if (d.macroName == "builtin") { builtin = true; }
			}
			if (builtin) { continue; }
			text = text + fields.typExprFieldNames[f] + " " +
				formatOf(fields.typExprFieldTypes[f], vertex) + "\n";
		}
	}
	return { kind: NodeKind.StringLiteral, line: vertex.line, column: vertex.column, value: text };
}

function splicedBuild(
	at: Node,
	base: string,
	product: string,
	build: Node | null,
	ir: Node | null,
	linked: Node | null,
	formats: Node | null,
	one: Node | null,
	segment: Node | null,
	vertex: Node,
	fragment: Node,
	effects: Node[],
): Node | null {
	if (build == null) { return null; }
	if (ir == null) { return null; }
	if (linked == null) { return null; }
	if (segment == null) { return null; }
	const program = product == "shaderProgram" || product == "materialProgram";
	let formatsArg: Node = createNodeAt(NodeKind.StringLiteral, { value: "" }, at.location);
	let productArg: Node = createNodeAt(NodeKind.StringLiteral, { value: product }, at.location);
	if (program) {
		if (formats == null) { return null; }
		if (one == null) { return null; }
		for (const entry of [vertex, fragment]) {
			productArg = createNodeAt(
				NodeKind.CallExpr,
				{ callee: one, arguments: [productArg, entry] },
				at.location,
			);
		}
		for (const e of effects) {
			productArg = createNodeAt(
				NodeKind.CallExpr,
				{ callee: one, arguments: [productArg, e] },
				e.location,
			);
		}
		formatsArg = createNodeAt(NodeKind.CallExpr, { callee: formats, arguments: [vertex, fragment] },
			at.location);
	}
	const lowered: Node[] = [];
	for (const e of effects) {
		lowered.push(
			createNodeAt(NodeKind.CallExpr, { callee: segment, arguments: [e] }, e.location),
		);
	}
	const args: Node[] = [
		createNodeAt(NodeKind.StringLiteral, { value: base }, at.location),
		createNodeAt(NodeKind.CallExpr, { callee: ir, arguments: [vertex] }, at.location),
		createNodeAt(NodeKind.CallExpr, { callee: linked, arguments: [fragment, vertex] }, at.location),
		formatsArg,
		productArg,
		createNodeAt(NodeKind.ArrayLiteral, { elements: lowered }, at.location),
		createNodeAt(NodeKind.StringLiteral, { value: "" }, at.location),
	];
	const declaration: Node = createNodeAt(NodeKind.VariableDecl, {
		declName: program ? base : base + "Module",
		declType: program ? "int32" : "",
		initializer: createNodeAt(NodeKind.CallExpr, { callee: build, arguments: args }, at.location),
		declKind: DeclKind.Const,
		nameLocation: at.location,
	}, at.location);
	return createNodeAt(NodeKind.SpliceMany, { spliceNodes: [declaration] }, at.location);
}

export macro shaderProgram(name: Node, vertex: Node, fragment: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("shaderProgram: the first argument names the program it declares", name);
	}
	const spliced = splicedBuild(name, name.name, "shaderProgram", bindSym("shaderBuild"),
		bindSym("glslIr"), bindSym("glslLinkedIr"), bindSym("vertexFormats"), bindSym("oneProgram"),
		bindSym("glslSegmentIr"), vertex, fragment, []);
	if (spliced == null) { error("shaderProgram: a macro it expands to is not in scope", name); }
	return spliced;
}

export macro materialProgram(name: Node, vertex: Node, fragment: Node, effects: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("materialProgram: the first argument names the program it declares", name);
	}
	if (effects.kind != NodeKind.ArrayLiteral) {
		error("materialProgram: the fourth argument is an array of segments", effects);
	}
	const spliced = splicedBuild(name, name.name, "materialProgram", bindSym("shaderBuild"),
		bindSym("glslIr"), bindSym("glslLinkedIr"), bindSym("vertexFormats"), bindSym("oneProgram"),
		bindSym("glslSegmentIr"), vertex, fragment, effects.elements);
	if (spliced == null) { error("materialProgram: a macro it expands to is not in scope", name); }
	return spliced;
}

export macro materialModule(name: Node, vertex: Node, fragment: Node, effects: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("materialModule: the first argument names the program it declares", name);
	}
	if (effects.kind != NodeKind.ArrayLiteral) {
		error("materialModule: the fourth argument is an array of segments", effects);
	}
	const spliced = splicedBuild(name, name.name, "materialModule", bindSym("shaderBuild"),
		bindSym("glslIr"), bindSym("glslLinkedIr"), null, null, bindSym("glslSegmentIr"), vertex,
		fragment, effects.elements);
	if (spliced == null) { error("materialModule: a macro it expands to is not in scope", name); }
	return spliced;
}

function buildArmIndex(): int32 {
	const arms = targetArms();
	for (let i = 0; i < arms.length; i++) {
		for (const all of arms[i].anyOfAll) {
			let set = true;
			for (const d of all) { if (define(d) == "") { set = false; } }
			if (set) { return i; }
		}
	}
	return -1;
}

function twoBackendBuild(): boolean {
	return define("android") != "" && define("voidVulkan") == "" && define("voidGles3") == "";
}

function armOfLanguage(language: string): int32 {
	const arms = targetArms();
	for (let i = 0; i < arms.length; i++) { if (arms[i].language == language) { return i; } }
	return -1;
}

// The place in targetArms of this build's shader language, -1 for a build that has none.
export macro buildArm(at: Node): Node {
	const index = buildArmIndex();
	return createNodeAt(NodeKind.StringLiteral, { value: String(index) }, at.location);
}

export macro shaderBuild(
	name: Node,
	vertex: Node,
	fragment: Node,
	formats: Node,
	product: Node,
	effects: Node,
	features: Node,
): Node {
	// The feature names the program is linked with on, ':'-separated as programKeys.txt writes
	// them, so one keyed specialisation of a stock row can be built; "" for none.
	const featureList = stringValue(features);
	const on: string[] = featureList == "" ? [] : featureList.split(":");
	const kind = stringValue(product);
	const base = stringValue(name);
	const compute = kind == "shaderCompute" || kind == "shaderComputeModule";
	function refused(message: string): never {
		error(kind + " '" + base + "': " + message, name);
	}
	function text(value: string): Node {
		return { kind: NodeKind.StringLiteral, line: name.line, column: name.column, value: value };
	}
	function flag(): Node {
		return { kind: NodeKind.BooleanLiteral, line: name.line, column: name.column, boolValue: true };
	}
	function integer(value: int32): Node {
		const literal: Node = {
			kind: NodeKind.NumberLiteral,
			line: name.line,
			column: name.column,
			value: value < 0 ? -value : value,
			isFloat: false,
			intVal: (value < 0 ? -value : value) as int64,
			outOfRangeText: "",
			isBitPattern: false,
		};
		if (value >= 0) { return literal; }
		return {
			kind: NodeKind.UnaryExpr,
			line: name.line,
			column: name.column,
			unaryOp: "-",
			operand: literal,
		};
	}
	function object(keys: string[], values: Node[]): Node {
		return {
			kind: NodeKind.ObjectLiteral,
			line: name.line,
			column: name.column,
			properties: values,
			keys: keys,
			keyLocations: [],
		};
	}
	function array(elements: Node[]): Node {
		return {
			kind: NodeKind.ArrayLiteral,
			line: name.line,
			column: name.column,
			elements: elements,
		};
	}
	function called(callee: string, args: Node[]): Node {
		const symbol = callee == "shaderModuleOf" ?
			bindSym("shaderModuleOf") :
			callee == "segmentModuleOf" ?
			bindSym("segmentModuleOf") :
			callee == "segmentModuleEither" ?
			bindSym("segmentModuleEither") :
			callee == "shaderBytecodeFromBase64" ?
			bindSym("shaderBytecodeFromBase64") :
			callee == "shaderComputeRegister" ?
			bindSym("shaderComputeRegister") :
			callee == "shaderModuleEither" ?
			bindSym("shaderModuleEither") :
			callee == "shaderComputeRegisterEither" ?
			bindSym("shaderComputeRegisterEither") :
			callee == "shaderProgramRegisterEither" ?
			bindSym("shaderProgramRegisterEither") :
			bindSym("shaderProgramRegister");
		if (symbol == null) { error(kind + ": " + callee + " is not in scope", name); }
		return {
			kind: NodeKind.CallExpr,
			line: name.line,
			column: name.column,
			callee: symbol,
			arguments: args,
		};
	}

	const segmentTexts: string[] = [];
	for (const e of effects.elements) { segmentTexts.push(stringValue(e)); }
	const module = compute ? computeModule(stringValue(vertex), []) :
		linkedProgram(stringValue(vertex), stringValue(fragment), on, segmentTexts);
	if (!module.ok) { refused(module.error); }
	const linked: ShaderModule = module.value;
	const twoBackends = twoBackendBuild();
	const armIndex = twoBackends ? armOfLanguage("spirv") : buildArmIndex();
	if (armIndex < 0) { error(kind + ": no shader target for this build's target", name); }
	function descriptorOf(armIndex: int32): Node {
		const arm = targetArms()[armIndex];
		const target = arm.target;
		const source = programSource(linked, target);
		if (!source.ok) { refused(source.error); }
		const s = source.value;
		if (s.refusal != "") { refused(s.refusal); }
		const bindingRefusal = shaderBindingsRefusal(
			s.reflection.bindings,
			isComputeSource(s),
			UNLIMITED_UNIFORM_BYTES,
		);
		if (bindingRefusal != "") { refused(bindingRefusal); }
		const fxc = arm.language == "hlsl5" ? findFxc(define("fxc")) : "";
		function blobBase64(stage: string, code: string): string {
			const found = stageBlob(arm.language, stage, code, s.entryPoint, fxc);
			if (found.error != "") { refused(found.error); }
			if (found.path != "") {
				const blob = readPublished(found.path);
				if (!blob.ok) { refused(stage + " bytecode " + found.path + " did not read: " + blob.error.message); }
				return bytesBase64(blob.value);
			}
			if (found.missing == "") { return ""; }
			const lacking = "no " + found.missing + " on this host";
			if (define("requireShaderBytecode") != "") {
				refused(stage + " has no " + arm.language + " bytecode: " + lacking);
			}
			warning(kind + " '" + base + "' " + stage + " keeps its " + arm.language + " text: " + lacking,
				name);
			return "";
		}
		function stageBase64(stage: string, code: string, words: uint32[]): string {
			return target == ShaderTarget.Spirv ? wordsBase64(words) : blobBase64(stage, code);
		}
		const vertexBase64 = compute ? "" : stageBase64("vertex", s.vertexCode, s.vertexWords);
		const fragmentBase64 = compute ? "" : stageBase64("fragment", s.fragmentCode, s.fragmentWords);
		const computeBase64 = compute ? stageBase64("compute", s.computeCode, s.computeWords) : "";
		const keepText = arm.language == "metal_ios";
		const bindings: Node[] = [];
		for (const b of s.reflection.bindings) {
			const keys: string[] = [];
			const values: Node[] = [];
			for (const f of bindingFields(b)) {
				keys.push(f.key);
				values.push(f.form == "number" ? integer(f.number) :
					f.form == "flag" ? flag() : text(f.text));
			}
			bindings.push(object(keys, values));
		}
		const attributes: Node[] = [];
		for (const a of s.reflection.attributes) {
			const keys = ["location"];
			const values = [integer(a.location)];
			const nativeName = a.nativeName;
			if (nativeName !== null) {
				keys.push("nativeName");
				values.push(text(nativeName));
			}
			keys.push("semanticIndex");
			values.push(integer(a.semanticIndex));
			const baseType = a.baseType;
			if (baseType !== null) {
				keys.push("baseType");
				values.push(text(baseType));
			}
			attributes.push(object(keys, values));
		}
		const stageKeys = compute ?
			["computeCode", "computeEntryPoint"] :
			["vertexCode", "vertexEntryPoint", "fragmentCode", "fragmentEntryPoint"];
		const stageValues = compute ?
			[text(computeBase64 != "" && !keepText ? "" : s.computeCode), text(s.entryPoint)] :
			[
				text(vertexBase64 != "" && !keepText ? "" : s.vertexCode),
				text(s.entryPoint),
				text(fragmentBase64 != "" && !keepText ? "" : s.fragmentCode),
				text(s.entryPoint),
			];
		const descriptorKeys = ["label"].concat(stageKeys).concat(["bindings", "attributes"]);
		const descriptorValues = [text(base)].concat(stageValues)
			.concat([array(bindings), array(attributes)]);
		if (computeBase64 != "") {
			descriptorKeys.push("computeBytecode");
			descriptorValues.push(called("shaderBytecodeFromBase64", [text(computeBase64)]));
		}
		if (compute) {
			descriptorKeys.push("workgroupSize");
			descriptorValues.push(array(s.reflection.workgroupSize.map((n) => integer(n))));
		}
		if (vertexBase64 != "") {
			descriptorKeys.push("vertexBytecode");
			descriptorValues.push(called("shaderBytecodeFromBase64", [text(vertexBase64)]));
		}
		if (fragmentBase64 != "") {
			descriptorKeys.push("fragmentBytecode");
			descriptorValues.push(called("shaderBytecodeFromBase64", [text(fragmentBase64)]));
		}
		if (s.reflection.readsVertexIndex) {
			descriptorKeys.push("readsVertexIndex");
			descriptorValues.push(flag());
		}
		if (s.reflection.readsInstanceIndex) {
			descriptorKeys.push("readsInstanceIndex");
			descriptorValues.push(flag());
		}
		return object(descriptorKeys, descriptorValues);
	}
	const printed: Node[] = twoBackends ?
		[descriptorOf(armIndex), descriptorOf(armOfLanguage("glsl300es"))] :
		[descriptorOf(armIndex)];
	const descriptor = twoBackends ? called("shaderModuleEither", printed) : printed[0];
	function slotsOf(resource: ResourceKind): Node {
		const slots = addedSlots(linked, stringValue(vertex), stringValue(fragment), on, segmentTexts,
			resource);
		if (!slots.ok) { refused(slots.error); }
		return array(slots.value.map((n) => integer(n)));
	}
	if (kind == "segmentModule") {
		return called(twoBackends ? "segmentModuleEither" : "segmentModuleOf",
			printed.concat([slotsOf(ResourceKind.Texture), slotsOf(ResourceKind.Sampler)]));
	}
	if (kind == "shaderModule" || kind == "shaderComputeModule" || kind == "materialModule") {
		return called("shaderModuleOf", [descriptor]);
	}
	if (kind == "shaderCompute") {
		return called(twoBackends ? "shaderComputeRegisterEither" : "shaderComputeRegister", printed);
	}
	const named = reflectProgram(module.value, 0, 1, ShaderTarget.Glsl430);
	if (!named.ok) { refused(named.error); }
	const vertexAttributes: Node[] = [];
	let offset = 0;
	for (const line of stringValue(formats).split("\n")) {
		if (line == "") { continue; }
		const parts = line.split(" ");
		for (const a of named.value.attributes) {
			if (a.nativeName !== parts[0]) { continue; }
			vertexAttributes.push(object(["format", "offset", "shaderLocation"],
				[text(parts[1]), integer(offset), integer(a.location)]));
		}
		offset += Number(parts[2]) as int32;
	}
	const buffer = object(["arrayStride", "stepMode", "attributes"],
		[integer(offset), text("vertex"), array(vertexAttributes)]);
	return called(twoBackends ? "shaderProgramRegisterEither" : "shaderProgramRegister",
		printed.concat([object(["buffers"], [array([buffer])])]));
}

export macro shaderModule(name: Node, vertex: Node, fragment: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("shaderModule: the first argument names the program it declares", name);
	}
	const spliced = splicedBuild(name, name.name, "shaderModule", bindSym("shaderBuild"),
		bindSym("glslIr"), bindSym("glslLinkedIr"), null, null, bindSym("glslSegmentIr"), vertex,
		fragment, []);
	if (spliced == null) { error("shaderModule: a macro it expands to is not in scope", name); }
	return spliced;
}

// The workgroup size is written beside the kernel, as glslCompute takes it.
export macro shaderCompute(name: Node, kernel: Node, workgroupSize: Node): Node {
	function literal(text: string): Node {
		return { kind: NodeKind.StringLiteral, line: name.line, column: name.column, value: text };
	}
	function called(callee: Node | null, args: Node[]): Node {
		if (callee == null) {
			error("shaderCompute: a macro it expands to is not in scope", name);
		}
		return {
			kind: NodeKind.CallExpr,
			line: name.line,
			column: name.column,
			callee,
			arguments: args,
		};
	}
	if (name.kind != NodeKind.Identifier) {
		error("shaderCompute: the first argument names the program it declares", name);
	}
	const base = name.name;
	return {
		kind: NodeKind.SpliceMany,
		line: name.line,
		column: name.column,
		spliceNodes: [
			{
				kind: NodeKind.VariableDecl,
				line: name.line,
				column: name.column,
				declName: base,
				declType: "int32",
				initializer: called(bindSym("shaderBuild"), [
					literal(base),
					called(bindSym("glslComputeIr"), [kernel, workgroupSize]),
					literal(""),
					literal(""),
					called(bindSym("oneProgram"), [literal("shaderCompute"), kernel]),
					{
						kind: NodeKind.ArrayLiteral,
						line: name.line,
						column: name.column,
						elements: [],
					},
					literal(""),
				]),
				declKind: DeclKind.Const,
				nameLocation: { line: name.line, column: name.column },
			},
		],
	};
}
