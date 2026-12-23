import {
	BindingKind,
	DUMMY_SAMPLER_BINDING,
	GPUShaderBinding,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUShaderStage,
	GPU_MAX_BIND_GROUP_ENTRIES,
	bindingKind,
} from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { entryPoint } from "../validate/shader.ms";
import { put, vacate } from "../pool.ms";
import { stop, stopOnMember } from "./stop";

export const MAX_STAGE_TEXTURES = 16;
export const MAX_STAGE_SAMPLERS = 16;
export const MAX_STAGE_STORAGE_BUFFERS = 8;
export const MAX_STAGE_STORAGE_TEXTURES = 4;

struct ShaderBinding {
	binding: int32;
	kind: BindingKind;
	visibility: int32;
}

struct ShaderSlot {
	compute: boolean;
	computeEntry: string;
	uniforms: ShaderBinding[8];
	uniformCount: int32;
	resources: ShaderBinding[GPU_MAX_BIND_GROUP_ENTRIES];
	resourceCount: int32;
}

export let shaders: Vec<ShaderSlot> = [{}];

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	const compute = descriptor.computeCode != "" || descriptor.computeBytecode.length > 0;
	let slot: ShaderSlot = {};
	for (const source of descriptor.bindings) {
		const kindName = source.kind;
		if (kindName == null) { continue; }
		const binding: ShaderBinding = {
			binding: source.binding,
			kind: bindingKind(kindName, "dummy"),
			visibility: source.visibility,
		};
		checkStorageMember(source, binding.kind);
		if (binding.kind == BindingKind.Uniform) {
			slot.uniforms[slot.uniformCount] = binding;
			slot.uniformCount += 1;
		} else if (
			!(binding.kind == BindingKind.Sampler && binding.binding == DUMMY_SAMPLER_BINDING)
		) {
			addResource(slot, binding);
		}
	}
	checkStageLimits(slot);
	if (compute) { slot.computeEntry = entryPoint(descriptor.computeEntryPoint); }
	slot.compute = compute;
	put(shaders, id, slot);
}

function checkStorageMember(binding: GPUShaderBinding, kind: BindingKind): void {
	if (kind == BindingKind.StorageBuffer) {
		const type: string = binding.bufferType ?? "";
		if (type != "storage" && type != "read-only-storage") {
			stopOnMember("GPUShaderBinding.bufferType", type);
		}
	}
	if (kind == BindingKind.StorageTexture) {
		const access: string = binding.storageAccess ?? "";
		if (access != "write-only" && access != "read-only" && access != "read-write") {
			stopOnMember("GPUShaderBinding.storageAccess", access);
		}
	}
}

function addResource(ref slot: ShaderSlot, resource: ShaderBinding): void {
	for (let r = 0; r < slot.resourceCount; r++) {
		if (
			slot.resources[r].binding == resource.binding && slot.resources[r].kind == resource.kind
		) {
			return;
		}
	}
	slot.resources[slot.resourceCount] = resource;
	slot.resourceCount += 1;
}

function checkStageLimits(slot: ShaderSlot): void {
	const stages: int32[] = [
		GPUShaderStage.VERTEX as int32,
		GPUShaderStage.FRAGMENT as int32,
		GPUShaderStage.COMPUTE as int32,
	];
	for (const stage of stages) {
		checkStageLimit(
			stage,
			"textures",
			slot.countIn(stage, BindingKind.Texture),
			MAX_STAGE_TEXTURES,
		);
		checkStageLimit(
			stage,
			"samplers",
			slot.countIn(stage, BindingKind.Sampler),
			MAX_STAGE_SAMPLERS,
		);
		checkStageLimit(
			stage,
			"storage buffers",
			slot.countIn(stage, BindingKind.StorageBuffer),
			MAX_STAGE_STORAGE_BUFFERS,
		);
		checkStageLimit(
			stage,
			"storage textures",
			slot.countIn(stage, BindingKind.StorageTexture),
			MAX_STAGE_STORAGE_TEXTURES,
		);
	}
}

function countIn(this slot: ShaderSlot, stage: int32, kind: BindingKind): int32 {
	let count = 0;
	for (let r = 0; r < slot.resourceCount; r++) {
		if (slot.resources[r].kind == kind && hasFlag(slot.resources[r].visibility, stage)) {
			count += 1;
		}
	}
	return count;
}

function checkStageLimit(stage: int32, what: string, count: int32, limit: int32): void {
	if (count > limit) {
		stop(`shader stage ${stage} binds ${count} ${what}, over the limit of ${limit}`);
	}
}

export function destroyShaderModule(module: GPUShaderModule): void {
	vacate(shaders, module.id);
}
