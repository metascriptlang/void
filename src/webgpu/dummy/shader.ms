import {
	BindingKind,
	DUMMY_SAMPLER_BINDING,
	GPUShaderBinding,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUShaderStage,
	GPUTextureFormat,
	GPU_MAX_BIND_GROUP_ENTRIES,
	bindingKind,
} from "../types.ms";
import { put, vacate } from "../pool.ms";
import { has, stop, stopOnMember } from "./stop";

export const MAX_STAGE_TEXTURES = 16;
export const MAX_STAGE_SAMPLERS = 16;
export const MAX_STAGE_STORAGE_BUFFERS = 8;
export const MAX_STAGE_STORAGE_TEXTURES = 4;

struct ShaderBinding {
	binding: int32;
	kind: BindingKind;
	visibility: int32;
	size: int32;
	storageFormat: GPUTextureFormat | null;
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
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kindName = descriptor.bindings[i].kind;
		if (kindName == null) { continue; }
		const binding: ShaderBinding = {
			binding: descriptor.bindings[i].binding,
			kind: bindingKind(kindName, "dummy"),
			visibility: descriptor.bindings[i].visibility,
			size: descriptor.bindings[i].size,
			storageFormat: descriptor.bindings[i].storageFormat,
		};
		bindingWritable(descriptor.bindings[i]);
		if (binding.kind == BindingKind.Uniform) {
			slot.uniforms[slot.uniformCount] = binding;
			slot.uniformCount += 1;
		} else if (!(binding.kind == BindingKind.Sampler && binding.binding == DUMMY_SAMPLER_BINDING)) {
			addResource(slot, binding);
		}
	}
	checkStageLimits(slot);
	if (compute) {
		slot.computeEntry = descriptor.computeEntryPoint == "" ? "main" : descriptor.computeEntryPoint;
	}
	slot.compute = compute;
	put(shaders, id, slot);
}

function bindingWritable(binding: GPUShaderBinding): boolean {
	const kind = binding.kind;
	if (kind == "storage-buffer") {
		const bufferType: string = binding.bufferType ?? "";
		if (bufferType == "storage") { return true; }
		if (bufferType == "read-only-storage") { return false; }
		return stopOnMember("GPUShaderBinding.bufferType", bufferType) == 0;
	}
	if (kind == "storage-texture") {
		const access: string = binding.storageAccess ?? "";
		if (access == "write-only" || access == "read-write") { return true; }
		if (access == "read-only") { return false; }
		return stopOnMember("GPUShaderBinding.storageAccess", access) == 0;
	}
	return false;
}

function addResource(ref slot: ShaderSlot, resource: ShaderBinding): void {
	for (let r = 0; r < slot.resourceCount; r++) {
		if (slot.resources[r].binding == resource.binding && slot.resources[r].kind == resource.kind) { return; }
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
		let sampled = 0;
		let samplerCount = 0;
		let storageBuffers = 0;
		let storageTextures = 0;
		for (let r = 0; r < slot.resourceCount; r++) {
			if (!has(slot.resources[r].visibility, stage)) { continue; }
			const kind = slot.resources[r].kind;
			if (kind == BindingKind.Texture) { sampled += 1; }
			if (kind == BindingKind.Sampler) { samplerCount += 1; }
			if (kind == BindingKind.StorageBuffer) { storageBuffers += 1; }
			if (kind == BindingKind.StorageTexture) { storageTextures += 1; }
		}
		checkStageLimit(stage, "textures", sampled, MAX_STAGE_TEXTURES);
		checkStageLimit(stage, "samplers", samplerCount, MAX_STAGE_SAMPLERS);
		checkStageLimit(stage, "storage buffers", storageBuffers, MAX_STAGE_STORAGE_BUFFERS);
		checkStageLimit(stage, "storage textures", storageTextures, MAX_STAGE_STORAGE_TEXTURES);
	}
}

function checkStageLimit(stage: int32, what: string, count: int32, limit: int32): void {
	if (count > limit) { stop(`shader stage ${stage} binds ${count} ${what}, over the limit of ${limit}`); }
}

export function destroyShaderModule(module: GPUShaderModule): void {
	vacate(shaders, module.id);
}
