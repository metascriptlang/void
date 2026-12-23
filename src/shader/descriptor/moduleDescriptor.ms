import { shaderBytecodeFromBase64 } from "../dxbc";
import { GPUShaderModuleDescriptor } from "../../webgpu/types.ms";
import { wordsBase64 } from "./base64";
import { ProgramSource, isComputeSource } from "./programSource";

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
	for (const binding of s.reflection.bindings) { out.bindings.push(binding); }
	for (let i = 0; i < s.reflection.attributes.length; i++) {
		out.attributes[i] = s.reflection.attributes[i];
	}
	return out;
}
