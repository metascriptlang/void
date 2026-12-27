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
import { uniformEntryBytes } from "../validate/bindGroup.ms";
import {
	bindGroupRecords,
	bufferRecords,
	layoutRecords,
	pipelineRecords,
	put,
	samplerRecords,
	shaderRecords,
	slotIndex,
	vacate,
	viewRecords,
} from "../pool.ms";
import { NO_BUFFER, buffers } from "./buffer";
import { WGPUTextureViewDimension } from "./constants";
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
	const shader = shaderRecords.slotIndex(
		pipelines[pipelineRecords.slotIndex(layoutRecords.slots[l].pipeline)].shader,
	);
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
			const buffer = bufferRecords.slotIndex(entry.buffer.id);
			entryBuffers[count] = buffers[buffer].native;
			ranges[count * 2] = entry.offset;
			ranges[count * 2 + 1] = group == GPU_UNIFORM_GROUP
				? uniformEntryBytes(entry, shaderRecords.slots[shader])
				: entryBytes(entry, bufferRecords.slots[buffer].size);
		} else if (entry.textureView.id != 0) {
			entryViews[count] = boundView(entry.textureView.id, shader, group, entry.binding);
		} else {
			entrySamplers[count] = samplers[samplerRecords.slotIndex(entry.sampler.id)].native;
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

function storageViewDimension(
	shader: int32,
	group: int32,
	binding: int32,
): WGPUTextureViewDimension | null {
	for (let r = 0; r < shaders[shader].resourceCount; r++) {
		const resource = shaders[shader].resources[r];
		if (resource.kind != BindingKind.StorageTexture) { continue; }
		if (addressesBinding(group, binding, resource.binding, resource.kind)) {
			return resource.viewDimension;
		}
	}
	return null;
}

function boundView(view: uint32, shader: int32, group: int32, binding: int32): Ptr<WgViewImpl> {
	const slot = views[viewRecords.slotIndex(view)];
	const expected = storageViewDimension(shader, group, binding);
	if (expected === null) { return slot.binding; }
	if (slot.dimension != expected) {
		stop(
			`bind group entry ${binding}: the view dimension ${slot.dimension as int32} differs ` +
				`from the shader's ${expected as int32}`,
		);
	}
	return slot.native;
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	const index = bindGroupRecords.slotIndex(bindGroup.id);
	wgReleaseBindGroup(bindGroups[index].native);
	vacate(bindGroups, bindGroup.id);
}
