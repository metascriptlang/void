import {
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPU_MAX_BIND_GROUP_ENTRIES,
} from "../types.ms";
import {
	bindGroupRecords,
	layoutRecords,
	pipelineRecords,
	put,
	shaderRecords,
	slotIndex,
	vacate,
	viewRecords,
} from "../pool.ms";
import { pipelines } from "./pipeline";
import { shaders } from "./shader";
import { samplesTexture } from "./shaderSlot";
import { checkSampledView, checkStorageView } from "./view";

export struct BindGroupSlot {
	entries: GPUBindGroupEntry[GPU_MAX_BIND_GROUP_ENTRIES];
	entryCount: int32;
}

export let bindGroups: Vec<BindGroupSlot> = [{}];

export function createBindGroup(id: uint32, descriptor: GPUBindGroupDescriptor): void {
	const l = layoutRecords.slotIndex(descriptor.layout.id);
	const group = layoutRecords.slots[l].group;
	const shader = shaderRecords.slotIndex(
		pipelines[pipelineRecords.slotIndex(layoutRecords.slots[l].pipeline)].shader,
	);
	let slot: BindGroupSlot = {};
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const entry: GPUBindGroupEntry = descriptor.entries[i];
		if (entry.buffer.id == 0 && entry.textureView.id == 0 && entry.sampler.id == 0) {
			continue;
		}
		checkEntryView(shader, group, entry);
		slot.entries[slot.entryCount] = entry;
		slot.entryCount += 1;
	}
	put(bindGroups, id, slot);
}

@noinline function checkEntryView(shader: int32, group: int32, entry: GPUBindGroupEntry): void {
	if (entry.textureView.id == 0) { return; }
	const v = viewRecords.slotIndex(entry.textureView.id);
	if (shaders[shader].samplesTexture(group, entry.binding)) {
		checkSampledView(entry.binding, v);
	} else {
		checkStorageView(entry, v);
	}
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	const index = bindGroupRecords.slotIndex(bindGroup.id);
	vacate(bindGroups, bindGroup.id);
}
