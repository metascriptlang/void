import {
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPU_MAX_BIND_GROUP_ENTRIES,
} from "../types.ms";
import { layoutRecords, put, slotIndex, vacate } from "../pool.ms";

struct BindGroupSlot {
	group: int32;
	entries: GPUBindGroupEntry[GPU_MAX_BIND_GROUP_ENTRIES];
	entryCount: int32;
}

export let bindGroups: Vec<BindGroupSlot> = [{}];

export function createBindGroup(id: uint32, descriptor: GPUBindGroupDescriptor): void {
	const l = layoutRecords.slotIndex(descriptor.layout.id);
	const group = layoutRecords.slots[l].group;
	let slot: BindGroupSlot = { group: group };
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const entry: GPUBindGroupEntry = descriptor.entries[i];
		if (entry.buffer.id == 0 && entry.textureView.id == 0 && entry.sampler.id == 0) {
			continue;
		}
		slot.entries[slot.entryCount] = entry;
		slot.entryCount += 1;
	}
	put(bindGroups, id, slot);
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	vacate(bindGroups, bindGroup.id);
}
