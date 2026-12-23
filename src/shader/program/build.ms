import { Node, NodeKind, bindSym, createNodeAt, define, stringValue, warning } from "std/meta";
import {
	bindingFields,
	bytesBase64,
	computeModule,
	isComputeSource,
	programSource,
	targetArms,
	wordsBase64,
} from "../descriptor";
import { readPublished } from "../cacheScratch";
import { findFxc } from "../dxbcCache";
import { shaderBytecodeFromBase64 } from "../dxbc";
import { ShaderTarget } from "../layout";
import { addedSlots, linkedProgram } from "../link";
import { ResourceKind, ShaderModule } from "../ir";
import { reflectProgram } from "../reflect";
import { UNLIMITED_UNIFORM_BYTES, shaderBindingsRefusal } from "../../webgpu/types.ms";
import {
	segmentModuleEither,
	segmentModuleOf,
	shaderComputeRegister,
	shaderComputeRegisterEither,
	shaderModuleEither,
	shaderModuleOf,
	shaderProgramRegister,
	shaderProgramRegisterEither,
} from "./register";
import { stageBlob } from "./stageBlob";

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
