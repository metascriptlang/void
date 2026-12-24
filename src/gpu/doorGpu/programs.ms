import { createShaderModule, destroy } from "../../webgpu/device.ms";
import {
	DUMMY_SAMPLER_BINDING,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
} from "../../webgpu/types.ms";
import { stop } from "../stop";
import { device } from "./device";
import { DOOR_UNIFORM_SLOTS, SAMPLER_BINDING_BASE, VIEW_SLOTS } from "./slots";

export struct DoorProgram {
	source: (index: int32) => GPUShaderModuleDescriptor;
	reflection: (index: int32) => GPUShaderModuleDescriptor;
	index: int32;
	layout: int32;
	derived: boolean;
	uniformMask: uint32;
	uniformBytes: int32[DOOR_UNIFORM_SLOTS];
	textureMask: uint32;
	samplerMask: uint32;
	storageMask: uint32;
}

struct ShaderRecord { module: GPUShaderModule; program: int32; }

export let programs: Vec<DoorProgram> = [];
let shaders: Vec<ShaderRecord> = [];

// `source(i)` builds the module of program i for i in 0..layoutIds.length; its masks are read from
// that module at the program's first use, so a program no pipeline asks for is never built.
export function doorRegisterPrograms(
	source: (index: int32) => GPUShaderModuleDescriptor,
	layoutIds: Readonly<Span<int32>>,
): int32 {
	return doorRegisterReflectedPrograms(source, source, layoutIds);
}

// As doorRegisterPrograms, with the masks read from `reflection(i)`, whose bindings are those of
// `source(i)` with no stage built, so a material made before its first draw builds no program.
export function doorRegisterReflectedPrograms(
	source: (index: int32) => GPUShaderModuleDescriptor,
	reflection: (index: int32) => GPUShaderModuleDescriptor,
	layoutIds: Readonly<Span<int32>>,
): int32 {
	const base = programs.length as int32;
	for (let i = 0; i < layoutIds.length; i++) {
		programs.push({
			source,
			reflection,
			index: i as int32,
			layout: layoutIds[i],
			derived: false,
			uniformMask: 0,
			uniformBytes: [0, 0, 0, 0, 0, 0, 0, 0],
			textureMask: 0,
			samplerMask: 0,
			storageMask: 0,
		});
	}
	return base;
}

function deriveProgram(program: int32): void {
	const record = programs[program];
	const reflected = record.reflection(record.index);
	let uniformMask: uint32 = 0;
	let textureMask: uint32 = 0;
	let samplerMask: uint32 = 0;
	let storageMask: uint32 = 0;
	let bytes: int32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
	for (const binding of reflected.bindings) {
		if (binding.kind == "uniform") {
			uniformMask |= (1 as uint32) << (binding.binding as uint32);
			bytes[binding.binding] = binding.size;
		} else if (binding.kind == "texture") {
			textureMask |= (1 as uint32) << (binding.binding as uint32);
		} else if (binding.kind == "sampler" && binding.binding != DUMMY_SAMPLER_BINDING) {
			const slot = binding.binding - SAMPLER_BINDING_BASE;
			samplerMask |= (1 as uint32) << (slot as uint32);
		} else if (binding.kind == "storage-buffer") {
			if (binding.binding < 0 || binding.binding >= VIEW_SLOTS) {
				stop(`program ${record.index} reads a storage buffer at binding ${binding.binding}; ` +
					`the door takes slots 0..${VIEW_SLOTS - 1}`);
			}
			storageMask |= (1 as uint32) << (binding.binding as uint32);
		}
	}
	programs[program] = {
		...record,
		derived: true,
		uniformMask,
		uniformBytes: bytes,
		textureMask,
		samplerMask,
		storageMask,
	};
}

export function programPlace(program: int32): int32 {
	if (program < 0 || program >= (programs.length as int32)) {
		stop("unregistered program id " + String(program));
	}
	if (!programs[program].derived) { deriveProgram(program); }
	return program;
}

export function doorProgramCount(): int32 { return programs.length as int32; }

export function doorProgramLayout(program: int32): int32 { return programs[programPlace(program)].layout; }
export function doorUniformSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].uniformMask;
}
export function doorTextureSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].textureMask;
}
export function doorSamplerSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].samplerMask;
}
export function doorStorageSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].storageMask;
}

export function doorUniformBlockBytes(program: int32, slot: int32): int32 {
	if (slot < 0 || slot >= DOOR_UNIFORM_SLOTS) { return 0; }
	return programs[programPlace(program)].uniformBytes[slot];
}

@noinline export function doorMakeShader(program: int32): uint32 {
	const record = programs[programPlace(program)];
	const module = device.createShaderModule(record.source(record.index));
	if (module.id == 0) { return 0; }
	shaders.push({ module, program });
	return module.id;
}

export function shaderProgram(shader: uint32): int32 {
	for (const record of shaders) {
		if (record.module.id == shader) { return record.program; }
	}
	stop("pipeline names shader " + String(shader) + ", which the door did not make");
}

export function doorDestroyShader(shader: uint32): void {
	for (let i = 0; i < shaders.length; i++) {
		if (shaders[i].module.id == shader) {
			shaders[i].module.destroy();
			shaders.splice(i, 1);
			return;
		}
	}
}

export function forgetShaders(): void { shaders.length = 0; }
