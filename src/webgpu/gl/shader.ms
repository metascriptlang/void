import {
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	stopOnUnportedMultisampledBindings,
	stopOnUnportedShaderBytecode,
} from "../types.ms";
import { put, shaderRecords, slotIndex, slotOf, vacate } from "../pool.ms";
import { cacheInvalidateProgram } from "./cache";
import { compilesInParallel, stopOnNoCompute } from "./context";
import { readDeferredGlError } from "./errors";
import { checkEntryPoint, link, resolveProgram } from "./program";
import { ShaderSlot, addBinding, checkPairTexture } from "./shaderSlot";
import { keepStarted, takeStarted } from "./startedPrograms";
import { oglDeleteProgram, oglProgramLinked, oglStartProgram } from "./glCalls";
when (android) {
	import { keepProgram, keptProgram, keptProgramPath } from "./keptPrograms";
}

export let shaders: Vec<ShaderSlot> = [{}];

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	stopOnUnportedMultisampledBindings("gl", descriptor);
	stopOnUnportedShaderBytecode("gl", descriptor);
	const compute = descriptor.computeCode != "";
	if (compute) { stopOnNoCompute("a compute GPUShaderModule"); }
	let slot: ShaderSlot = { attributes: descriptor.attributes, compute: compute };
	for (const binding of descriptor.bindings) { slot.addBinding(binding, descriptor.label); }
	for (let p = 0; p < slot.pairCount; p++) {
		checkPairTexture(slot, slot.pairs[p].textureBinding);
	}
	if (compute) {
		slot.computeEntry = descriptor.computeEntryPoint == ""
			? "main"
			: descriptor.computeEntryPoint;
	}
	when (android) {
		readDeferredGlError();
		slot.program = keptProgram(keptPathOf(descriptor));
	}
	if (slot.program == 0) {
		if (compilesInParallel && !compute) {
			startProgram(id, slot, descriptor);
			return;
		}
		link(slot, descriptor);
		keepLinked(slot.program, descriptor);
	}
	resolveProgram(slot, descriptor);
	put(shaders, id, slot);
}

when (android) {
	const KEPT_PROGRAMS = "glPrograms";

	function keptPathOf(descriptor: GPUShaderModuleDescriptor): string {
		return keptProgramPath(
			KEPT_PROGRAMS,
			[descriptor.vertexCode, descriptor.fragmentCode, descriptor.computeCode],
		);
	}

	function keepLinked(program: uint32, descriptor: GPUShaderModuleDescriptor): void {
		keepProgram(KEPT_PROGRAMS, keptPathOf(descriptor), program);
	}
} else {
	@inline function keepLinked(program: uint32, descriptor: GPUShaderModuleDescriptor): void {}
}

// Where the driver compiles on threads of its own, what a render module holds is started and the
// module finished when a pipeline is made of it (PlayCanvas webgl-shader.js:316-466 @e8346e7).
function startProgram(id: uint32, slot: ShaderSlot, descriptor: GPUShaderModuleDescriptor): void {
	checkEntryPoint(descriptor.vertexEntryPoint, descriptor.label);
	checkEntryPoint(descriptor.fragmentEntryPoint, descriptor.label);
	let started = slot;
	started.program = oglStartProgram(descriptor.vertexCode, descriptor.fragmentCode);
	keepStarted(id, started.program, descriptor);
	put(shaders, id, started);
}

export function finishProgram(id: uint32): void {
	const descriptor = takeStarted(id);
	if (descriptor === null) { return; }
	const s = slotOf(id);
	if (oglProgramLinked(shaders[s].program) == 0) {
		oglDeleteProgram(shaders[s].program);
		link(shaders[s], descriptor);
	}
	keepLinked(shaders[s].program, descriptor);
	resolveProgram(shaders[s], descriptor);
}

export function destroyShaderModule(module: GPUShaderModule): void {
	const index = shaderRecords.slotIndex(module.id);
	const _unfinished = takeStarted(module.id);
	cacheInvalidateProgram(shaders[index].program);
	oglDeleteProgram(shaders[index].program);
	vacate(shaders, module.id);
}
