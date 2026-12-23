import {
	BindingKind,
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_UNIFORM_GROUP,
	labelOf,
	labelText,
} from "../types.ms";
import { addressesBinding, entryBytes } from "../validate.ms";
import {
	bindGroupRecords,
	bufferRecords,
	layoutRecords,
	pipelineRecords,
	put,
	record,
	samplerRecords,
	shaderRecords,
	slotIndex,
	vacate,
	viewRecords,
} from "../pool.ms";
import { NO_BUFFER, buffers } from "./buffer";
import { pipelines } from "./pipeline";
import { NO_SAMPLER, samplers } from "./sampler";
import { shaders } from "./shader";
import { stop } from "./stop";
import { NO_VIEW, views } from "./texture";
import {
	WgBindGroupImpl,
	WgBufferImpl,
	WgSamplerImpl,
	WgViewImpl,
	wgCreateBindGroup,
	wgReleaseBindGroup,
} from "./wgpu.h";

export const NO_BIND_GROUP = null as unknown as Ptr<WgBindGroupImpl>;

struct BindGroupSlot {
	group: int32;
	native: Ptr<WgBindGroupImpl>;
}

export let bindGroups: Vec<BindGroupSlot> = [{}];

export function createBindGroup(id: uint32, descriptor: GPUBindGroupDescriptor): void {
	const l = layoutRecords.slotIndex(descriptor.layout.id);
	const group = layoutRecords.slots[l].group;
	const shader = shaderRecords.slotIndex(pipelines[pipelineRecords.slotIndex(layoutRecords.slots[l].pipeline)].shader);
	let slot: BindGroupSlot = { group: group };
	let count = 0;
	let bindings: int32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	let entryBuffers: Ptr<WgBufferImpl>[GPU_MAX_BIND_GROUP_ENTRIES] = [NO_BUFFER];
	let ranges: int64[GPU_MAX_BIND_GROUP_ENTRIES * 2] = [0];
	let entryViews: Ptr<WgViewImpl>[GPU_MAX_BIND_GROUP_ENTRIES] = [NO_VIEW];
	let entrySamplers: Ptr<WgSamplerImpl>[GPU_MAX_BIND_GROUP_ENTRIES] = [NO_SAMPLER];
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const entry: GPUBindGroupEntry = descriptor.entries[i];
		if (entry.buffer.id == 0 && entry.textureView.id == 0 && entry.sampler.id == 0) {
			continue;
		}
		if (entry.buffer.id != 0) {
			const buffer = buffers[bufferRecords.slotIndex(entry.buffer.id)].native;
			if (group == GPU_UNIFORM_GROUP) {
				const size = uniformEntrySize(shader, entry);
				entryBuffers[count] = buffer;
				ranges[count * 2] = entry.offset;
				ranges[count * 2 + 1] = size;
			} else {
				const size = storageEntrySize(entry);
				entryBuffers[count] = buffer;
				ranges[count * 2] = entry.offset;
				ranges[count * 2 + 1] = size;
			}
		} else if (entry.textureView.id != 0) {
			const v = viewRecords.slotIndex(entry.textureView.id);
			const r = resourceIndex(shader, group, entry.binding);
			if (r >= 0 && shaders[shader].resources[r].kind == BindingKind.StorageTexture) {
				entryViews[count] = storageView(shader, r, v, entry.binding);
			} else {
				entryViews[count] = views[v].binding;
			}
		} else {
			const sampler = samplers[samplerRecords.slotIndex(entry.sampler.id)].native;
			entrySamplers[count] = sampler;
		}
		bindings[count] = entry.binding;
		count += 1;
	}
	slot.native = wgCreateBindGroup(
		shaders[shader].groupLayouts[group],
		count,
		bindings[0],
		entryBuffers[0],
		ranges[0],
		entryViews[0],
		entrySamplers[0],
		labelText(descriptor.label),
	);
	if (slot.native == null) {
		stop(`wgpuDeviceCreateBindGroup failed for ${labelOf(descriptor.label)}`);
	}
	put(bindGroups, id, slot);
}

function uniformEntrySize(shader: int32, entry: GPUBindGroupEntry): int64 {
	for (let u = 0; u < shaders[shader].uniformCount; u++) {
		const binding = shaders[shader].uniforms[u];
		if (addressesBinding(GPU_UNIFORM_GROUP, entry.binding, binding.binding, BindingKind.Uniform)) {
			return entry.size == 0 ? binding.size as int64 : entry.size;
		}
	}
	stop(`bind group entry ${entry.binding} (Uniform) is not a binding of the pipeline's shader`);
}

function resourceIndex(shader: int32, group: int32, binding: int32): int32 {
	for (let r = 0; r < shaders[shader].resourceCount; r++) {
		const resource = shaders[shader].resources[r];
		if (addressesBinding(group, binding, resource.binding, resource.kind)) { return r; }
	}
	return -1;
}

function storageEntrySize(entry: GPUBindGroupEntry): int64 {
	return entryBytes(entry, bufferRecords.record(entry.buffer.id).size);
}

function storageView(shader: int32, r: int32, v: int32, binding: int32): Ptr<WgViewImpl> {
	const expected = shaders[shader].resources[r];
	if (views[v].dimension != expected.viewDimension) {
		stop(`bind group entry ${binding}: the view dimension ${views[v].dimension} differs from the shader's ${expected.viewDimension}`);
	}
	return views[v].native;
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	const index = bindGroupRecords.slotIndex(bindGroup.id);
	wgReleaseBindGroup(bindGroups[index].native);
	vacate(bindGroups, bindGroup.id);
}
