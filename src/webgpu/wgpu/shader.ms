import {
	BindingKind,
	GPUShaderBinding,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUShaderStage,
	GPUTextureFormat,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_SHADER_BINDINGS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	bindingKind,
	labelOf,
	labelText,
	stopOnUnportedShaderBindings,
	stopOnUnportedShaderBytecode,
} from "../types.ms";
import { put, shaderRecords, slotIndex, vacate } from "../pool.ms";
import {
	LAYOUT_STRIDE,
	LayoutKind,
	WGPUBufferBindingType,
	WGPUStorageTextureAccess,
	WGPUTextureViewDimension,
} from "./constants";
import {
	bindingViewDimension,
	sampleType,
	samplerType,
	storageAccess,
	storageBufferType,
} from "./conv";
import { stop } from "./stop";
import { storageFormatOf } from "./texture";
import {
	WgLayoutImpl,
	WgModuleImpl,
	wgCreateLayout,
	wgCreateModule,
	wgReleaseLayout,
	wgReleaseModule,
} from "./wgpu.h";

const MAX_UNIFORM_WGSL_BINDING = 16;
const MAX_RESOURCE_WGSL_BINDING = 128;

struct ShaderBinding {
	binding: int32;
	kind: BindingKind;
	visibility: int32;
	bindingType: int32;
	viewDimension: WGPUTextureViewDimension;
	storageFormat: int32;
	size: int32;
	format: GPUTextureFormat | null;
}

struct ShaderSlot {
	vertex: Ptr<WgModuleImpl>;
	fragment: Ptr<WgModuleImpl>;
	compute: Ptr<WgModuleImpl>;
	vertexEntry: string;
	fragmentEntry: string;
	computeEntry: string;
	groupLayouts: Ptr<WgLayoutImpl>[2];
	uniforms: ShaderBinding[GPU_MAX_UNIFORM_BLOCKS];
	uniformCount: int32;
	resources: ShaderBinding[GPU_MAX_BIND_GROUP_ENTRIES];
	resourceCount: int32;
}

export let shaders: Vec<ShaderSlot> = [{}];

function bindingType(binding: GPUShaderBinding, kind: BindingKind): int32 {
	return match (kind) {
		BindingKind.Uniform => 0,
		BindingKind.Texture => sampleType(binding.sampleType ?? "") as int32,
		BindingKind.Sampler => samplerType(binding.samplerType ?? "filtering") as int32,
		BindingKind.StorageBuffer => storageBufferType(binding.bufferType ?? "") as int32,
		BindingKind.StorageTexture => storageAccess(binding.storageAccess ?? "") as int32,
	};
}

export function entryPoint(name: string): string { return name == "" ? "main" : name; }

function createModule(code: string, label: string | null): Ptr<WgModuleImpl> {
	const module = wgCreateModule(code, labelText(label));
	if (module == null) { stop(`wgpuDeviceCreateShaderModule failed for ${labelOf(label)}`); }
	return module;
}

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	stopOnUnportedShaderBindings("wgpu", descriptor);
	stopOnUnportedShaderBytecode("wgpu", descriptor);
	const compute = descriptor.computeCode != "";
	let slot: ShaderSlot = {};
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kindName = descriptor.bindings[i].kind;
		if (kindName == null) { continue; }
		const kind = bindingKind(kindName, "wgpu");
		const native: ShaderBinding = {
			binding: descriptor.bindings[i].binding,
			kind: kind,
			visibility: descriptor.bindings[i].visibility,
			bindingType: bindingType(descriptor.bindings[i], kind),
			viewDimension: bindingViewDimension(descriptor.bindings[i].viewDimension ?? ""),
			storageFormat: kind == BindingKind.StorageTexture ? storageFormatOf(descriptor.bindings[i].storageFormat, "GPUShaderBinding.storageFormat") as int32 : 0,
			size: descriptor.bindings[i].size,
			format: descriptor.bindings[i].storageFormat,
		};
		checkBinding(native, descriptor.bindings[i].group);
		if (kind == BindingKind.Uniform) {
			slot.uniforms[slot.uniformCount] = native;
			slot.uniformCount += 1;
		} else {
			if (slot.resourceCount == GPU_MAX_BIND_GROUP_ENTRIES) {
				stop(`shader ${labelOf(descriptor.label)} has over ${GPU_MAX_BIND_GROUP_ENTRIES} resource bindings (binding ${native.binding})`);
			}
			slot.resources[slot.resourceCount] = native;
			slot.resourceCount += 1;
		}
	}
	if (compute) {
		slot.compute = createModule(descriptor.computeCode, descriptor.label);
		slot.computeEntry = entryPoint(descriptor.computeEntryPoint);
	} else {
		slot.vertex = createModule(descriptor.vertexCode, descriptor.label);
		slot.fragment = createModule(descriptor.fragmentCode, descriptor.label);
		slot.vertexEntry = entryPoint(descriptor.vertexEntryPoint);
		slot.fragmentEntry = entryPoint(descriptor.fragmentEntryPoint);
	}
	const uniformEntries = new Array<int32>(GPU_MAX_SHADER_BINDINGS * LAYOUT_STRIDE);
	for (let u = 0; u < slot.uniformCount; u++) {
		const binding = slot.uniforms[u];
		packLayoutEntry(uniformEntries, u, binding.binding, binding.visibility, LayoutKind.Uniform, 0, WGPUTextureViewDimension.TwoD, 0);
	}
	slot.groupLayouts[GPU_UNIFORM_GROUP] = wgCreateLayout(uniformEntries[0], slot.uniformCount, labelText(descriptor.label));
	const resourceEntries = new Array<int32>(GPU_MAX_SHADER_BINDINGS * LAYOUT_STRIDE);
	for (let r = 0; r < slot.resourceCount; r++) {
		const binding = slot.resources[r];
		const layoutKind = match (binding.kind) {
			BindingKind.Texture => LayoutKind.Texture,
			BindingKind.Sampler => LayoutKind.Sampler,
			BindingKind.StorageBuffer => LayoutKind.StorageBuffer,
			BindingKind.StorageTexture => LayoutKind.StorageTexture,
			BindingKind.Uniform => LayoutKind.Uniform,
		};
		packLayoutEntry(resourceEntries, r, binding.binding, binding.visibility, layoutKind, binding.bindingType, binding.viewDimension, binding.storageFormat);
	}
	slot.groupLayouts[GPU_RESOURCE_GROUP] = wgCreateLayout(resourceEntries[0], slot.resourceCount, labelText(descriptor.label));
	const uniformLayout = slot.groupLayouts[GPU_UNIFORM_GROUP];
	if (uniformLayout == null || slot.groupLayouts[GPU_RESOURCE_GROUP] == null) {
		stop(`wgpuDeviceCreateBindGroupLayout failed for ${labelOf(descriptor.label)}`);
	}
	put(shaders, id, slot);
}

function packLayoutEntry(
	entries: int32[],
	index: int32,
	binding: int32,
	visibility: int32,
	kind: LayoutKind,
	bindingType: int32,
	viewDimension: WGPUTextureViewDimension,
	storageFormat: int32,
): void {
	const at = index * LAYOUT_STRIDE;
	entries[at] = binding;
	entries[at + 1] = visibility;
	entries[at + 2] = kind as int32;
	entries[at + 3] = bindingType;
	entries[at + 4] = viewDimension as int32;
	entries[at + 5] = storageFormat;
}

@noinline function checkBinding(native: ShaderBinding, group: int32): void {
	const uniform = native.kind == BindingKind.Uniform;
	const kind = native.kind.toString();
	const limit = uniform ? MAX_UNIFORM_WGSL_BINDING : MAX_RESOURCE_WGSL_BINDING;
	if (native.binding < 0 || native.binding >= limit) {
		const last = limit - 1;
		const binding = native.binding;
		stop(`shader binding ${binding} is outside the WGSL group ${group} range 0..${last}`);
	}
	const writable = (native.kind == BindingKind.StorageBuffer && native.bindingType == (WGPUBufferBindingType.Storage as int32))
		|| (native.kind == BindingKind.StorageTexture && native.bindingType != (WGPUStorageTextureAccess.ReadOnly as int32));
	if (writable && (native.visibility & (GPUShaderStage.VERTEX as int32)) != 0) {
		stop(`shader binding ${native.binding} is writable storage in the vertex stage, which WebGPU does not allow`);
	}
	if (native.kind == BindingKind.StorageTexture && (native.viewDimension == WGPUTextureViewDimension.Cube || native.viewDimension == WGPUTextureViewDimension.CubeArray)) {
		stop(`shader binding ${native.binding} is a storage texture with a cube viewDimension, which WebGPU does not allow`);
	}
}

export function destroyShaderModule(module: GPUShaderModule): void {
	const index = shaderRecords.slotIndex(module.id);
	wgReleaseModule(shaders[index].vertex);
	wgReleaseModule(shaders[index].fragment);
	wgReleaseModule(shaders[index].compute);
	wgReleaseLayout(shaders[index].groupLayouts[GPU_UNIFORM_GROUP]);
	wgReleaseLayout(shaders[index].groupLayouts[GPU_RESOURCE_GROUP]);
	vacate(shaders, module.id);
}
