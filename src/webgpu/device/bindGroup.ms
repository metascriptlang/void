import * as backend from "./backend";
import {
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPUDevice,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_UNIFORM_GROUP,
} from "../types.ms";
import {
	cachedLimits,
	checkedBindGroupEntry,
	checkedBindGroupSet,
	dynamicIndexOf,
	dynamicRoomOf,
	entryBuffersOf,
	entryEndOf,
	entryTexturesOf,
	uniformEntryCount,
} from "../validate.ms";
import {
	allocate,
	bindGroupRecords,
	free,
	layoutRecords,
	pipelineRecords,
	record,
	shaderRecords,
	slotIndex,
	store,
} from "../pool.ms";
import { useDevice } from "./deviceThread";

@inline export function createBindGroup(
	this self: GPUDevice,
	descriptor: GPUBindGroupDescriptor,
): GPUBindGroup {
	useDevice("GPUDevice.createBindGroup");
	defer backend.endUse();
	const layout = layoutRecords.record(descriptor.layout.id);
	const group = layout.group;
	const shader = shaderRecords.record(
		pipelineRecords.slots[pipelineRecords.slotIndex(layout.pipeline)].shader,
	);
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const entry: GPUBindGroupEntry = descriptor.entries[i];
		if (entry.buffer.id != 0 || entry.textureView.id != 0 || entry.sampler.id != 0) {
			checkedBindGroupEntry(entry, group, shader);
		}
	}
	return storedBindGroup(descriptor);
}

export function storedBindGroup(descriptor: GPUBindGroupDescriptor): GPUBindGroup {
	const layout = layoutRecords.record(descriptor.layout.id);
	const group = layout.group;
	const shader = shaderRecords.record(
		pipelineRecords.slots[pipelineRecords.slotIndex(layout.pipeline)].shader,
	);
	const id = allocate(bindGroupRecords);
	store(bindGroupRecords, {
		id: id,
		group: group,
		pipeline: layout.pipeline,
		dynamicCount: group == GPU_UNIFORM_GROUP ? uniformEntryCount(descriptor) : 0,
		dynamicIndex: dynamicIndexOf(descriptor),
		dynamicRoom: group == GPU_UNIFORM_GROUP ? dynamicRoomOf(descriptor, shader) : [0],
		buffers: entryBuffersOf(descriptor),
		textures: entryTexturesOf(descriptor),
		entryEnd: entryEndOf(descriptor),
	});
	backend.createBindGroup(id, descriptor);
	return { id: id };
}

export function checkedBoundGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	if (bindGroup.id == 0) { return; }
	checkedBindGroupSet(
		index,
		bindGroupRecords.slots[bindGroupRecords.slotIndex(bindGroup.id)],
		dynamicOffsets,
		cachedLimits().minUniformBufferOffsetAlignment as uint32,
	);
}

@inline export function destroy(this self: GPUBindGroup): void {
	useDevice("GPUBindGroup.destroy");
	defer backend.endUse();
	backend.destroyBindGroup(self);
	free(bindGroupRecords, self.id);
}
