import { GPUShaderModuleDescriptor } from "../../webgpu/types.ms";
import { DoorLayout, doorRegisterLayouts, doorRegisterPrograms } from "../../gpu/doorGpu.ms";
import { registerComputePrograms } from "../../gpu/doorCompute.ms";
import { runningVulkan } from "../../webgpu/running.ms";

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
