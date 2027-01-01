import { Node, bindSym, define, stringValue, warning } from "std/meta";
import {
	computeModule,
	isComputeSource,
	programSource,
	programSourceOrAbsent,
	targetArms,
	wordsBase64,
} from "../descriptor";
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
import { cpuDescriptor } from "./cpuModule";
import { StageBytecode, descriptorNode } from "./descriptorNode";
import {
	ObjectFields,
	addField,
	arrayNode,
	callNode,
	integerNode,
	objectNode,
	textNode,
} from "../nodes";
import { blobBase64, stageBlob } from "./stageBlob";

export function buildArmIndex(): int32 {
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

export function twoBackendBuild(): boolean {
	return define("android") != "" && define("voidVulkan") == "" && define("voidGles3") == "";
}

export function armOfLanguage(language: string): int32 {
	const arms = targetArms();
	for (let i = 0; i < arms.length; i++) { if (arms[i].language == language) { return i; } }
	return -1;
}

// The place in targetArms of this build's shader language, -1 for a build that has none.
export macro buildArm(at: Node): Node { return textNode(String(buildArmIndex()), at); }

function doorBufferNode(m: ShaderModule, formats: string, at: Node): Result<Node, string> {
	const named = try reflectProgram(m, 0, 1, ShaderTarget.Glsl430);
	const attributes: Node[] = [];
	let offset = 0;
	for (const line of formats.split("\n")) {
		if (line == "") { continue; }
		const parts = line.split(" ");
		for (const a of named.attributes) {
			if (a.nativeName !== parts[0]) { continue; }
			const attribute = new ObjectFields();
			addField(attribute, "format", textNode(parts[1], at));
			addField(attribute, "offset", integerNode(offset, at));
			addField(attribute, "shaderLocation", integerNode(a.location, at));
			attributes.push(objectNode(attribute, at));
		}
		offset += Number(parts[2]) as int32;
	}
	const buffer = new ObjectFields();
	addField(buffer, "arrayStride", integerNode(offset, at));
	addField(buffer, "stepMode", textNode("vertex", at));
	addField(buffer, "attributes", arrayNode(attributes, at));
	return Result.ok(objectNode(buffer, at));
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
	// One whose vertex stage reads storage, which GLSL ES 3.00 has none of: its module is empty there.
	const stored = kind == "storedSegmentModule";
	function refused(message: string): never {
		error(kind + " '" + base + "': " + message, name);
	}
	function called(callee: Node | null, args: Node[]): Node {
		if (callee == null) {
			error(kind + ": a function it expands to is not in scope", name);
		}
		return callNode(callee, args, name);
	}

	const segmentTexts: string[] = [];
	for (const e of effects.elements) { segmentTexts.push(stringValue(e)); }
	const module = compute ? computeModule(stringValue(vertex), []) :
		linkedProgram(stringValue(vertex), stringValue(fragment), on, segmentTexts);
	if (!module.ok) { refused(module.error); }
	const linked: ShaderModule = module.value;
	const cpu = define("voidCpu") != "";
	const twoBackends = !cpu && twoBackendBuild();
	if (cpu && compute) { refused("a CPU build (-d:voidCpu) runs no compute"); }
	const armIndex = cpu ? 0 : twoBackends ? armOfLanguage("spirv") : buildArmIndex();
	if (armIndex < 0) { error(kind + ": no shader target for this build's target", name); }
	function descriptorOf(armIndex: int32): Node {
		if (cpu) {
			// A surface is drawn against depth, which never asks for whole areas.
			const surface = kind == "segmentModule" || kind == "materialModule" || stored;
			const made = cpuDescriptor(linked, base, name, !surface);
			if (!made.ok) { refused(made.error); }
			return made.value;
		}
		const arm = targetArms()[armIndex];
		const source = stored ? programSourceOrAbsent(linked, arm.target, true) :
			programSource(linked, arm.target);
		if (!source.ok) { refused(source.error); }
		const s = source.value;
		if (s.refusal != "" && !stored) { refused(s.refusal); }
		const bindingRefusal = shaderBindingsRefusal(
			s.reflection.bindings,
			isComputeSource(s),
			UNLIMITED_UNIFORM_BYTES,
		);
		if (bindingRefusal != "") { refused(bindingRefusal); }
		const fxc = arm.language == "hlsl5" ? findFxc(define("fxc")) : "";
		function compiledBase64(stage: string, code: string): string {
			const blob = stageBlob(arm.language, stage, code, s.entryPoint, fxc);
			const base64 = blobBase64(blob, stage);
			if (!base64.ok) { refused(base64.error); }
			if (blob.path == "" && blob.missing != "") {
				const lacking = "no " + blob.missing + " on this host";
				if (define("requireShaderBytecode") != "") {
					refused(stage + " has no " + arm.language + " bytecode: " + lacking);
				}
				warning(kind + " '" + base + "' " + stage + " keeps its " + arm.language +
					" text: " + lacking, name);
			}
			return base64.value;
		}
		function bytecodeOf(stage: string, code: string, words: uint32[]): Node | null {
			const base64 = arm.target == ShaderTarget.Spirv ? wordsBase64(words) :
				compiledBase64(stage, code);
			if (base64 == "") { return null; }
			return called(bindSym("shaderBytecodeFromBase64"), [textNode(base64, name)]);
		}
		const bytecode = new StageBytecode();
		if (compute) {
			bytecode.compute = bytecodeOf("compute", s.computeCode, s.computeWords);
		} else {
			bytecode.vertex = bytecodeOf("vertex", s.vertexCode, s.vertexWords);
			bytecode.fragment = bytecodeOf("fragment", s.fragmentCode, s.fragmentWords);
		}
		return descriptorNode(base, s, bytecode, arm.language == "metal_ios", null, name);
	}
	const printed: Node[] = twoBackends ?
		[descriptorOf(armIndex), descriptorOf(armOfLanguage("glsl300es"))] :
		[descriptorOf(armIndex)];
	function slotsOf(resource: ResourceKind): Node {
		const slots = addedSlots(linked, stringValue(vertex), stringValue(fragment), on,
			segmentTexts, resource);
		if (!slots.ok) { refused(slots.error); }
		return arrayNode(slots.value.map((n) => integerNode(n, name)), name);
	}
	if (kind == "segmentModule" || stored) {
		return called(
			twoBackends ? bindSym("segmentModuleEither") : bindSym("segmentModuleOf"),
			printed.concat([slotsOf(ResourceKind.Texture), slotsOf(ResourceKind.Sampler)]),
		);
	}
	if (kind == "shaderModule" || kind == "shaderComputeModule" || kind == "materialModule") {
		return called(bindSym("shaderModuleOf"),
			[twoBackends ? called(bindSym("shaderModuleEither"), printed) : printed[0]]);
	}
	if (kind == "shaderCompute") {
		return called(twoBackends ? bindSym("shaderComputeRegisterEither") :
			bindSym("shaderComputeRegister"), printed);
	}
	const buffer = doorBufferNode(linked, stringValue(formats), name);
	if (!buffer.ok) { refused(buffer.error); }
	const layout = new ObjectFields();
	addField(layout, "buffers", arrayNode([buffer.value], name));
	return called(twoBackends ? bindSym("shaderProgramRegisterEither") :
		bindSym("shaderProgramRegister"), printed.concat([objectNode(layout, name)]));
}
