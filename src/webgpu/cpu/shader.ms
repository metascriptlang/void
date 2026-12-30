import { GPUCpuProgram, GPUShaderModule, GPUShaderModuleDescriptor } from "../types.ms";
import { put, vacate } from "../pool.ms";
import {
	createShaderModule as checkShaderModule,
	destroyShaderModule as forgetShaderModule,
} from "../dummy/shader";

export let programs: Vec<GPUCpuProgram> = [{}];

// The stages as text, which a SceneKit build (-d:voidSceneKit) draws the screen with.
struct ShaderCode {
	label: string;
	vertex: string;
	fragment: string;
}

export let codes: Vec<ShaderCode> = [{ label: "", vertex: "", fragment: "" }];

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	checkShaderModule(id, descriptor);
	put(programs, id, descriptor.cpu);
	put(codes, id, {
		label: descriptor.label ?? "",
		vertex: descriptor.vertexCode,
		fragment: descriptor.fragmentCode,
	});
}

export function destroyShaderModule(module: GPUShaderModule): void {
	forgetShaderModule(module);
	vacate(programs, module.id);
	vacate(codes, module.id);
}
