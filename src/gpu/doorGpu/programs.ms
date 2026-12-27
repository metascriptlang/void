import { createShaderModule, destroy } from "../../webgpu/device.ms";
import {
	DUMMY_SAMPLER_BINDING,
	GPUShaderBinding,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
} from "../../webgpu/types.ms";
import { stop } from "../stop";
import { device } from "./device";
import { DOOR_SAMPLER_BINDING_BASE, DOOR_UNIFORM_SLOTS, DOOR_VIEW_SLOTS, slotBit } from "./slots";
import { NO_SHADER, ShaderId } from "../handles";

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

function takeBinding(this ref record: DoorProgram, binding: GPUShaderBinding): void {
	const kind = binding.kind;
	if (kind == null) { return; }
	const at = binding.binding;
	match (kind) {
		"uniform" => {
			record.uniformMask |= slotBit(at);
			record.uniformBytes[at] = binding.size;
		},
		"texture" => { record.textureMask |= slotBit(at); },
		"storage-texture" => {},
		"sampler" => {
			if (at != DUMMY_SAMPLER_BINDING) {
				record.samplerMask |= slotBit(at - DOOR_SAMPLER_BINDING_BASE);
			}
		},
		"storage-buffer" => {
			if (at < 0 || at >= DOOR_VIEW_SLOTS) {
				stop(`program ${record.index} reads a storage buffer at binding ${at}; ` +
					`the door takes slots 0..${DOOR_VIEW_SLOTS - 1}`);
			}
			record.storageMask |= slotBit(at);
		},
	}
}

function deriveProgram(program: int32): void {
	const reflected = programs[program].reflection(programs[program].index);
	let derived: DoorProgram = { ...programs[program], derived: true };
	for (const binding of reflected.bindings) { derived.takeBinding(binding); }
	programs[program] = derived;
}

export function programPlace(program: int32): int32 {
	if (program < 0 || program >= (programs.length as int32)) {
		stop(`unregistered program id ${program}`);
	}
	if (!programs[program].derived) { deriveProgram(program); }
	return program;
}

export function doorProgramCount(): int32 { return programs.length as int32; }

export function doorProgramLayout(program: int32): int32 {
	return programs[programPlace(program)].layout;
}
export function doorUniformSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].uniformMask;
}
// Bit n set when `program` samples a texture at view slot n, or declares sampler slot n, read off
// its shader desc.
export function doorTextureSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].textureMask;
}
export function doorSamplerSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].samplerMask;
}
// Bit n set when `program` reads a storage buffer at view slot n.
export function doorStorageSlotMask(program: int32): uint32 {
	return programs[programPlace(program)].storageMask;
}

// Bytes of the block `program` declares at `slot`, 0 for none, read off its shader desc.
export function doorUniformBlockBytes(program: int32, slot: int32): int32 {
	if (slot < 0 || slot >= DOOR_UNIFORM_SLOTS) { return 0; }
	return programs[programPlace(program)].uniformBytes[slot];
}

// `program` is what a PipelineKey holds and materials name through their layer's own enum.
@noinline export function doorMakeShader(program: int32): ShaderId {
	const record = programs[programPlace(program)];
	const module = device.createShaderModule(record.source(record.index));
	if (module.id == 0) { return NO_SHADER; }
	shaders.push({ module, program });
	return module.id as ShaderId;
}

export function shaderProgram(shader: ShaderId): int32 {
	for (const record of shaders) {
		if (record.module.id == shader) { return record.program; }
	}
	stop(`pipeline names shader ${shader}, which the door did not make`);
}

export function doorDestroyShader(shader: ShaderId): void {
	for (let i = 0; i < shaders.length; i++) {
		if (shaders[i].module.id == shader) {
			shaders[i].module.destroy();
			shaders.splice(i, 1);
			return;
		}
	}
}

export function forgetShaders(): void { shaders.length = 0; }
