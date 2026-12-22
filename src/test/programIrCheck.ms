import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { bindingFields } from "../shader/descriptor";
import { ShaderTarget } from "../shader/layout";
import { gpu3dShaderModule } from "../void3d/programModules.ms";
import { programModuleFor } from "../void3d/programIr.ms";
import { PROGRAM_IR_ROWS } from "../void3d/programIrRows.ms";
import { GPU3D_PROGRAM_TABLE_LENGTH } from "../void3d/programTableData.ms";
import { representativePrograms } from "./programRepresentatives";
import { gpu3dShaderModuleReflection as wgslReflection } from "../void3d/programModules/wgslReflection.ms";
import { gpu3dShaderModuleReflection as glslEsReflection } from "../void3d/programModules/glsl300esReflection.ms";
import {
	doorRegisterPrograms,
	doorRegisterReflectedPrograms,
	doorSamplerSlotMask,
	doorStorageSlotMask,
	doorTextureSlotMask,
	doorUniformBlockBytes,
	doorUniformSlotMask,
} from "../gpu/doorGpu.ms";
import { stop } from "../gpu/stop";

function nativeTarget(): ShaderTarget {
	when (windows) {
		return ShaderTarget.Hlsl5;
	} else when (macos) {
		return ShaderTarget.Msl;
	} else {
		return ShaderTarget.Glsl430;
	}
}

function sameDescriptor(generated: GPUShaderModuleDescriptor,
	printed: GPUShaderModuleDescriptor): string {
	if (generated.label != printed.label) { return "label"; }
	if (generated.vertexEntryPoint != printed.vertexEntryPoint ||
		generated.fragmentEntryPoint != printed.fragmentEntryPoint ||
		generated.computeEntryPoint != printed.computeEntryPoint) {
		return "entry point";
	}
	if (generated.vertexCode != "" && generated.vertexCode != printed.vertexCode) {
		return "vertex code";
	}
	if (generated.fragmentCode != "" && generated.fragmentCode != printed.fragmentCode) {
		return "fragment code";
	}
	if (generated.computeCode != "" && generated.computeCode != printed.computeCode) {
		return "compute code";
	}
	if (generated.readsVertexIndex != printed.readsVertexIndex ||
		generated.readsInstanceIndex != printed.readsInstanceIndex) {
		return "index reads";
	}
	for (let i = 0; i < 3; i++) {
		if (generated.workgroupSize[i] != printed.workgroupSize[i]) { return "workgroup size"; }
	}
	if (generated.bindings.length != printed.bindings.length) { return "binding count"; }
	for (let i = 0; i < generated.bindings.length; i++) {
		const a = bindingFields(generated.bindings[i]).map((f) => f.key + "=" + f.text).join(",");
		const b = bindingFields(printed.bindings[i]).map((f) => f.key + "=" + f.text).join(",");
		if (a != b) { return "binding " + String(i) + " " + a + " vs " + b; }
	}
	for (let i = 0; i < generated.attributes.length; i++) {
		const a = generated.attributes[i];
		const b = printed.attributes[i];
		if (a.location != b.location || a.nativeName != b.nativeName ||
			a.semanticIndex != b.semanticIndex || a.baseType != b.baseType) {
			return "attribute " + String(i);
		}
	}
	return "";
}

test "each preset, stage and feature's program linked and printed from its stage IR equals the generated module" {
	assert PROGRAM_IR_ROWS.length == (GPU3D_PROGRAM_TABLE_LENGTH as int64);
	const target = nativeTarget();
	for (const i of representativePrograms()) {
		const difference = sameDescriptor(gpu3dShaderModule(i), programModuleFor(i, target));
		if (difference != "") {
			console.error("program " + String(i) + " " + PROGRAM_IR_ROWS[i] + ": " + difference);
		}
		assert difference == "";
	}
}

test "each web arm's reflection table holds the bindings and attributes its program links to" {
	for (const i of representativePrograms()) {
		const wgsl = sameDescriptor(wgslReflection(i), programModuleFor(i, ShaderTarget.Wgsl));
		const glslEs = sameDescriptor(glslEsReflection(i), programModuleFor(i, ShaderTarget.Glsl300es));
		if (wgsl != "" || glslEs != "") {
			console.error("program " + String(i) + " " + PROGRAM_IR_ROWS[i] + ": wgsl " + wgsl + ", glsl300es " + glslEs);
		}
		assert wgsl == "" && glslEs == "";
	}
}

test "a program registered with its reflection reads the masks of its module without building it" {
	for (const i of representativePrograms()) {
		const built = doorRegisterPrograms((_index: int32): GPUShaderModuleDescriptor =>
			programModuleFor(i, ShaderTarget.Wgsl), [0]);
		const reflected = doorRegisterReflectedPrograms(
			(index: int32): GPUShaderModuleDescriptor => stop("program " + String(index) + " was built"),
			(_index: int32): GPUShaderModuleDescriptor => wgslReflection(i),
			[0],
		);
		assert doorUniformSlotMask(reflected) == doorUniformSlotMask(built);
		assert doorTextureSlotMask(reflected) == doorTextureSlotMask(built);
		assert doorSamplerSlotMask(reflected) == doorSamplerSlotMask(built);
		assert doorStorageSlotMask(reflected) == doorStorageSlotMask(built);
		for (let slot = 0; slot < 8; slot++) {
			assert doorUniformBlockBytes(reflected, slot) == doorUniformBlockBytes(built, slot);
		}
	}
}
