import { computeModule, programSource } from "../shader/descriptor";
import { ShaderTarget } from "../shader/layout";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";

export function computeDescriptor(
	label: string, text: string, target: ShaderTarget,
): GPUShaderModuleDescriptor {
	const module = computeModule(text, []);
	if (!module.ok) { console.log(`${label}: ${module.error}`); unreachable; }
	const source = programSource(module.value, target);
	if (!source.ok) { console.log(`${label}: ${source.error}`); unreachable; }
	if (source.value.refusal != "") {
		console.log(`${label}: ${source.value.refusal}`);
		unreachable;
	}
	let descriptor: GPUShaderModuleDescriptor = {
		label,
		computeCode: source.value.computeCode,
		computeEntryPoint: source.value.entryPoint,
	};
	descriptor.workgroupSize = [
		source.value.reflection.workgroupSize[0],
		source.value.reflection.workgroupSize[1],
		source.value.reflection.workgroupSize[2],
	];
	for (let i = 0; i < source.value.reflection.bindings.length; i++) {
		descriptor.bindings.push(source.value.reflection.bindings[i]);
	}
	return descriptor;
}
