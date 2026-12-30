import { GPUCpuProgram, GPUShaderModule, GPUShaderModuleDescriptor } from "../types.ms";
import { put, vacate } from "../pool.ms";
import {
	createShaderModule as checkShaderModule,
	destroyShaderModule as forgetShaderModule,
} from "../dummy/shader";

export let programs: Vec<GPUCpuProgram> = [{}];

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	checkShaderModule(id, descriptor);
	put(programs, id, descriptor.cpu);
}

export function destroyShaderModule(module: GPUShaderModule): void {
	forgetShaderModule(module);
	vacate(programs, module.id);
}
