import {
	BindingKind,
	DEFAULT_SAMPLE_TYPE,
	DEFAULT_VIEW_DIMENSION,
	GPUShaderBinding,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_SHADER_BINDINGS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	bindingKind,
	labelOf,
	labelText,
	refuse,
	stopOnUnportedMultisampledBindings,
	stopOnUnportedShaderBytecode,
} from "../types.ms";
import { entryPoint } from "../validate/shader.ms";
import { wgslBindingRefusal } from "../validate/webgpuRules.ms";
import { put, shaderRecords, slotIndex, vacate } from "../pool.ms";
import { LAYOUT_STRIDE, LayoutKind, WGPUTextureViewDimension } from "./constants";
import {
	sampleType,
	samplerType,
	storageAccess,
	storageBufferType,
	viewDimensionOf,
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

struct ShaderBinding {
	binding: int32;
	kind: BindingKind;
	visibility: int32;
	bindingType: int32;
	viewDimension: WGPUTextureViewDimension;
	storageFormat: int32;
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
		BindingKind.Texture => sampleType(binding.sampleType ?? DEFAULT_SAMPLE_TYPE) as int32,
		BindingKind.Sampler => samplerType(binding.samplerType ?? "filtering") as int32,
		BindingKind.StorageBuffer => storageBufferType(binding.bufferType ?? "") as int32,
		BindingKind.StorageTexture => storageAccess(binding.storageAccess ?? "") as int32,
	};
}

function createModule(code: string, label: string | null): Ptr<WgModuleImpl> {
	const module = wgCreateModule(code, labelText(label));
	if (module == null) { stop(`wgpuDeviceCreateShaderModule failed for ${labelOf(label)}`); }
	return module;
}

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	stopOnUnportedMultisampledBindings("wgpu", descriptor);
	stopOnUnportedShaderBytecode("wgpu", descriptor);
	const compute = descriptor.computeCode != "";
	let slot: ShaderSlot = {};
	for (const source of descriptor.bindings) {
		const kindName = source.kind;
		if (kindName == null) { continue; }
		const kind = bindingKind(kindName);
		const native: ShaderBinding = {
			binding: source.binding,
			kind: kind,
			visibility: source.visibility,
			bindingType: bindingType(source, kind),
			viewDimension: viewDimensionOf(source.viewDimension ?? DEFAULT_VIEW_DIMENSION),
			storageFormat: kind == BindingKind.StorageTexture
				? storageFormatOf(source.storageFormat, "GPUShaderBinding.storageFormat") as int32
				: 0,
		};
		refuse(wgslBindingRefusal(source, kind));
		if (kind == BindingKind.Uniform) {
			slot.uniforms[slot.uniformCount] = native;
			slot.uniformCount += 1;
		} else {
			if (slot.resourceCount == GPU_MAX_BIND_GROUP_ENTRIES) {
				stop(
					`shader ${labelOf(descriptor.label)} has over ${GPU_MAX_BIND_GROUP_ENTRIES} ` +
						`resource bindings (binding ${native.binding})`,
				);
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
	slot.groupLayouts[GPU_UNIFORM_GROUP] = createLayout(
		slot.uniforms,
		slot.uniformCount,
		descriptor.label,
	);
	slot.groupLayouts[GPU_RESOURCE_GROUP] = createLayout(
		slot.resources,
		slot.resourceCount,
		descriptor.label,
	);
	put(shaders, id, slot);
}

function createLayout(
	bindings: Readonly<Span<ShaderBinding>>,
	count: int32,
	label: string | null,
): Ptr<WgLayoutImpl> {
	const entries = new Array<int32>(GPU_MAX_SHADER_BINDINGS * LAYOUT_STRIDE);
	for (let i = 0; i < count; i++) { packLayoutEntry(entries, i * LAYOUT_STRIDE, bindings[i]); }
	const layout = wgCreateLayout(entries[0], count, labelText(label));
	if (layout == null) { stop(`wgpuDeviceCreateBindGroupLayout failed for ${labelOf(label)}`); }
	return layout;
}

function packLayoutEntry(entries: int32[], at: int32, binding: ShaderBinding): void {
	entries[at] = binding.binding;
	entries[at + 1] = binding.visibility;
	entries[at + 2] = layoutKind(binding.kind) as int32;
	entries[at + 3] = binding.bindingType;
	entries[at + 4] = binding.viewDimension as int32;
	entries[at + 5] = binding.storageFormat;
}

function layoutKind(kind: BindingKind): LayoutKind {
	return match (kind) {
		BindingKind.Uniform => LayoutKind.Uniform,
		BindingKind.Texture => LayoutKind.Texture,
		BindingKind.Sampler => LayoutKind.Sampler,
		BindingKind.StorageBuffer => LayoutKind.StorageBuffer,
		BindingKind.StorageTexture => LayoutKind.StorageTexture,
	};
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
