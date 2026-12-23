import {
	BindingKind,
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_SHADER_BINDINGS,
	GPU_UNIFORM_GROUP,
} from "../types.ms";
import {
	BindGroupRecord,
	bindGroupRecords,
	layoutRecords,
	put,
	shaderRecords,
	slotIndex,
	slotOf,
	vacate,
} from "../pool.ms";
import { pipelines } from "./pipeline";
import { NativeBinding, shaders } from "./shader";

struct ResolvedBinding {
	binding: int32;
	kind: BindingKind;
	vertexStage: boolean;
	fragmentStage: boolean;
	nativeSlot: int32;
	entry: int32 | null;
	dynamicIndex: int32;
	offset: int64;
	id: uint32;
}

struct BindGroupSlot {
	entries: GPUBindGroupEntry[GPU_MAX_BIND_GROUP_ENTRIES];
	entryCount: int32;
	resolved: ResolvedBinding[GPU_MAX_SHADER_BINDINGS];
	resolvedCount: int32;
}

export let bindGroups: Vec<BindGroupSlot> = [{}];

export function createBindGroup(id: uint32, descriptor: GPUBindGroupDescriptor): void {
	const l = layoutRecords.slotIndex(descriptor.layout.id);
	const group = layoutRecords.slots[l].group;
	let slot: BindGroupSlot = {};
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const entry: GPUBindGroupEntry = descriptor.entries[i];
		if (entry.buffer.id == 0 && entry.textureView.id == 0 && entry.sampler.id == 0) {
			continue;
		}
		slot.entries[slot.entryCount] = entry;
		slot.entryCount += 1;
	}
	const record = bindGroupRecords.slots[slotOf(id)];
	const s = shaderRecords.slotIndex(pipelines[slotOf(record.pipeline)].shader);
	if (group == GPU_UNIFORM_GROUP) {
		for (let u = 0; u < shaders[s].uniformCount; u++) {
			slot.resolve(record, shaders[s].uniforms[u]);
		}
	} else {
		for (let r = 0; r < shaders[s].resourceCount; r++) {
			slot.resolve(record, shaders[s].resources[r]);
		}
	}
	put(bindGroups, id, slot);
}

function resolve(
	this ref slot: BindGroupSlot,
	record: BindGroupRecord,
	binding: NativeBinding,
): void {
	const e = slot.entryFor(binding.binding);
	let resolved: ResolvedBinding = {
		binding: binding.binding,
		kind: binding.kind,
		vertexStage: binding.vertexStage,
		fragmentStage: binding.fragmentStage,
		nativeSlot: binding.nativeSlot,
		entry: e,
		dynamicIndex: -1,
	};
	if (e !== null) {
		resolved.offset = slot.entries[e].offset;
		resolved.dynamicIndex = record.dynamicIndex[e];
		resolved.id = slot.entries[e].resourceId(binding.kind);
	}
	slot.resolved[slot.resolvedCount] = resolved;
	slot.resolvedCount += 1;
}

function entryFor(this slot: BindGroupSlot, binding: int32): int32 | null {
	for (let e = 0; e < slot.entryCount; e++) {
		if (slot.entries[e].binding == binding) { return e; }
	}
	return null;
}

function resourceId(this entry: GPUBindGroupEntry, kind: BindingKind): uint32 {
	return match (kind) {
		BindingKind.Texture | BindingKind.StorageTexture => entry.textureView.id,
		BindingKind.Sampler => entry.sampler.id,
		BindingKind.Uniform | BindingKind.StorageBuffer => entry.buffer.id,
	};
}

export function destroyBindGroup(bindGroup: GPUBindGroup): void {
	bindGroupRecords.slotIndex(bindGroup.id);
	vacate(bindGroups, bindGroup.id);
}
