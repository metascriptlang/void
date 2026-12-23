import { vulkanShaderModuleCreate } from "../vulkan.h";
import {
	DESCRIPTOR_SAMPLED_IMAGE,
	DESCRIPTOR_SAMPLER,
	DESCRIPTOR_STORAGE_BUFFER,
	DESCRIPTOR_STORAGE_IMAGE,
	DESCRIPTOR_UNIFORM_BUFFER_DYNAMIC,
} from "../constants";
import { shaderStages } from "../conv";
import { pipelineLayoutFor, setLayoutIndex } from "../descriptor";
import { ResourceError, checked } from "../status";
import { giveUpPipelines } from "../warmPipelines";
import { NO_ALLOCATION, RetiredKind, VulkanResources, retire } from "../resources";
import {
	BindingKind,
	GPUShaderBinding,
	GPUShaderModuleDescriptor,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	bindingKind,
	stop,
	stopOnUnportedMultisampledBindings,
} from "../../types.ms";
import { put, slotOf, vacate } from "../../pool.ms";
import { GROUPS, ShaderBinding, ShaderNative, VulkanPipelines } from "./state";

function bindingWritable(binding: GPUShaderBinding): boolean {
	if (binding.kind == "storage-buffer") {
		const bufferType: string = binding.bufferType ?? "";
		return match (bufferType) {
			"storage" => true,
			"read-only-storage" => false,
			_ => {
				stop(`vulkan: GPUShaderBinding.bufferType '${bufferType}' is not a storage type`);
			},
		};
	}
	if (binding.kind == "storage-texture") {
		const access: string = binding.storageAccess ?? "";
		return match (access) {
			"write-only" | "read-write" => true,
			"read-only" => false,
			_ => { stop(`vulkan: GPUShaderBinding.storageAccess '${access}' is not supported`); },
		};
	}
	return false;
}

export function descriptorType(kind: BindingKind): uint32 {
	return match (kind) {
		BindingKind.Uniform => DESCRIPTOR_UNIFORM_BUFFER_DYNAMIC,
		BindingKind.Texture => DESCRIPTOR_SAMPLED_IMAGE,
		BindingKind.Sampler => DESCRIPTOR_SAMPLER,
		BindingKind.StorageBuffer => DESCRIPTOR_STORAGE_BUFFER,
		BindingKind.StorageTexture => DESCRIPTOR_STORAGE_IMAGE,
	};
}

@noinline function refuseRenderStorage(binding: int32): never {
	stop(
		`vulkan: shader binding ${binding} is writable storage or a storage texture in a render ` +
			`stage, which the vulkan backend does not track inside a render pass yet`,
	);
}

@noinline function refuseText(stage: string): never {
	stop(
		`vulkan: GPUShaderModuleDescriptor.${stage}Code is text; Vulkan takes SPIR-V in ` +
			`${stage}Bytecode`,
	);
}

function module(code: string, bytes: Vec<uint8>, stage: string): Result<uint64, ResourceError> {
	if (bytes.length == 0) {
		if (code != "") { refuseText(stage); }
		return Result.ok(0 as uint64);
	}
	let native: uint64 = 0;
	try checked(vulkanShaderModuleCreate(bytes[0], bytes.length as uint64, native));
	return Result.ok(native);
}

export function entryName(name: string): string { return name == "" ? "main" : name; }

function sortedBindings(ref shader: ShaderNative): void {
	for (let i = 1; i < shader.bindingCount; i++) {
		const moving = shader.bindings[i];
		let j = i - 1;
		while (j >= 0 && shader.bindings[j].binding > moving.binding) {
			shader.bindings[j + 1] = shader.bindings[j];
			j -= 1;
		}
		shader.bindings[j + 1] = moving;
	}
}

function setKey(shader: ShaderNative, group: int32): Vec<uint32> {
	let key: Vec<uint32> = [];
	for (let i = 0; i < shader.bindingCount; i++) {
		if (shader.bindings[i].group != group) { continue; }
		key.push(shader.bindings[i].binding as uint32);
		key.push(descriptorType(shader.bindings[i].kind));
		key.push(shader.bindings[i].stages);
	}
	return key;
}

function retireModules(ref r: VulkanResources, shader: ShaderNative): void {
	if (shader.vertexOrCompute != 0) {
		retire(r, RetiredKind.Shader, shader.vertexOrCompute, NO_ALLOCATION);
	}
	if (shader.fragment != 0) { retire(r, RetiredKind.Shader, shader.fragment, NO_ALLOCATION); }
}

function readBindings(ref shader: ShaderNative, descriptor: GPUShaderModuleDescriptor): void {
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kindName = descriptor.bindings[i].kind;
		if (kindName == null) { continue; }
		const binding: ShaderBinding = {
			group: descriptor.bindings[i].group,
			binding: descriptor.bindings[i].binding,
			kind: bindingKind(kindName, "vulkan"),
			stages: shaderStages(descriptor.bindings[i].visibility),
			writable: bindingWritable(descriptor.bindings[i]),
			size: descriptor.bindings[i].size,
			viewDimension: descriptor.bindings[i].viewDimension,
		};
		if (!shader.compute && (binding.writable || binding.kind == BindingKind.StorageTexture)) {
			refuseRenderStorage(binding.binding);
		}
		shader.bindings[shader.bindingCount] = binding;
		shader.bindingCount += 1;
	}
	sortedBindings(shader);
}

function computeModule(
	ref shader: ShaderNative,
	descriptor: GPUShaderModuleDescriptor,
): Result<void, ResourceError> {
	shader.computeEntry = entryName(descriptor.computeEntryPoint);
	shader.vertexOrCompute = try module(
		descriptor.computeCode,
		descriptor.computeBytecode,
		"compute",
	);
	if (shader.vertexOrCompute == 0) {
		stop("vulkan: a compute GPUShaderModule needs computeBytecode");
	}
	return Result.ok(null);
}

function renderModules(
	ref r: VulkanResources,
	ref shader: ShaderNative,
	descriptor: GPUShaderModuleDescriptor,
): Result<void, ResourceError> {
	shader.vertexEntry = entryName(descriptor.vertexEntryPoint);
	shader.fragmentEntry = entryName(descriptor.fragmentEntryPoint);
	shader.vertexOrCompute = try module(
		descriptor.vertexCode,
		descriptor.vertexBytecode,
		"vertex",
	);
	if (shader.vertexOrCompute == 0) {
		stop("vulkan: a render GPUShaderModule needs vertexBytecode");
	}
	const fragment = module(descriptor.fragmentCode, descriptor.fragmentBytecode, "fragment");
	if (!fragment.ok) {
		retireModules(r, shader);
		return Result.err(fragment.error);
	}
	shader.fragment = fragment.value;
	return Result.ok(null);
}

export function createShaderModule(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	id: uint32,
	descriptor: GPUShaderModuleDescriptor,
): Result<void, ResourceError> {
	stopOnUnportedMultisampledBindings("vulkan", descriptor);
	let shader: ShaderNative = {
		compute: descriptor.computeCode != "" || descriptor.computeBytecode.length > 0,
	};
	readBindings(shader, descriptor);
	for (let g = 0; g < GROUPS; g++) {
		shader.sets[g] = try setLayoutIndex(r.descriptors, setKey(shader, g));
	}
	shader.layout = try pipelineLayoutFor(
		r.descriptors,
		r.descriptors.setLayoutNative(shader.sets[GPU_UNIFORM_GROUP]),
		r.descriptors.setLayoutNative(shader.sets[GPU_RESOURCE_GROUP]),
	);
	if (shader.compute) {
		try computeModule(shader, descriptor);
	} else {
		try renderModules(r, shader, descriptor);
	}
	put(p.shaders, id, shader);
	return Result.ok(null);
}

export function destroyShaderModule(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	id: uint32,
): void {
	giveUpPipelines();
	retireModules(r, p.shaders[slotOf(id)]);
	vacate(p.shaders, id);
}
