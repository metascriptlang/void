import { vulkanDescriptorSetWrite } from "../vulkan.h";
import { recordingSerial } from "../queue";
import { LAYOUT_GENERAL, LAYOUT_SHADER_READ_ONLY, samplingStages } from "../conv";
import { NO_SET, SetAllocation, allocateSet, deallocateSet } from "../descriptor";
import { ResourceError, VULKAN_OK, VulkanResources, failure } from "../resources";
import {
	BindingKind,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPUTextureViewDimension,
	GPU_MAX_BIND_GROUP_ENTRIES,
	stop,
} from "../../types.ms";
import { entryBytes } from "../../validate.ms";
import {
	bufferRecords,
	layoutRecords,
	pipelineRecords,
	put,
	slotOf,
	vacate,
	viewRecords,
} from "../../pool.ms";
import { descriptorType } from "./shader";
import { BindGroupNative, GroupAccess, VulkanPipelines } from "./state";

@passC("-I../../../../deps/vulkan-headers/include");

function entryEmpty(entry: GPUBindGroupEntry): boolean {
	return entry.buffer.id == 0 && entry.textureView.id == 0 && entry.sampler.id == 0;
}

function entryFor(descriptor: GPUBindGroupDescriptor, group: int32, binding: int32): int32 {
	for (let e = 0; e < GPU_MAX_BIND_GROUP_ENTRIES; e++) {
		if (!entryEmpty(descriptor.entries[e]) && descriptor.entries[e].binding == binding) { return e; }
	}
	stop(`bind group ${group} has no entry for the shader's binding ${binding}`);
}

@noinline function refuseEntry(group: int32, entry: GPUBindGroupEntry, needs: string): never {
	stop(`bind group ${group} entry ${entry.binding} needs ${needs}`);
}

function viewDimensionOf(dimension: GPUTextureViewDimension): string {
	const name: string = dimension;
	return name == "" ? "2d" : name;
}

export function createBindGroup(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	id: uint32,
	descriptor: GPUBindGroupDescriptor,
): Result<void, ResourceError> {
	const layout = layoutRecords.record(descriptor.layout.id);
	const group = layout.group;
	const shader = p.shaders[slotOf(pipelineRecords.record(layout.pipeline).shader)];
	const setLayout = shader.sets[group];
	let native: BindGroupNative = { allocation: NO_SET, rotated: NO_SET };
	let words: Vec<uint32> = [];
	let handles: Vec<uint64> = [];
	let offsets: Vec<uint64> = [];
	let slices: Vec<uint64> = [];
	let ranges: Vec<uint64> = [];
	for (let i = 0; i < shader.bindingCount; i++) {
		const binding = shader.bindings[i];
		if (binding.group != group) { continue; }
		const entry = descriptor.entries[entryFor(descriptor, group, binding.binding)];
		let imageLayout: int32 = 0;
		let handle: uint64 = 0;
		let offset: uint64 = 0;
		let slice: uint64 = 0;
		let range: uint64 = 0;
		let access: GroupAccess = { kind: binding.kind, writable: binding.writable, stages: samplingStages(binding.stages), id: 0, firstMip: 0, mipCount: 0 };
		if (binding.kind == BindingKind.Uniform || binding.kind == BindingKind.StorageBuffer) {
			const b = slotOf(entry.buffer.id);
			range = binding.kind == BindingKind.Uniform ? binding.size as uint64 : entryBytes(entry, bufferRecords.slots[b].size) as uint64;
			handle = r.buffers[b].native;
			offset = entry.offset as uint64;
			slice = r.buffers[b].slice;
			access.id = entry.buffer.id;
		} else if (binding.kind == BindingKind.Sampler) {
			handle = r.samplers[slotOf(entry.sampler.id)];
		} else {
			const view = viewRecords.record(entry.textureView.id);
			const wanted = viewDimensionOf(binding.viewDimension ?? "2d");
			if (wanted != view.dimension) { refuseEntry(group, entry, `a ${wanted} view, not ${view.dimension}`); }
			imageLayout = binding.kind == BindingKind.Texture ? LAYOUT_SHADER_READ_ONLY : LAYOUT_GENERAL;
			handle = r.views[slotOf(entry.textureView.id)].binding;
			access.id = view.texture;
			access.firstMip = view.baseMip;
			access.mipCount = view.mipCount;
		}
		words.push(binding.binding as uint32);
		words.push(descriptorType(binding.kind));
		words.push(imageLayout as uint32);
		handles.push(handle);
		offsets.push(offset);
		slices.push(slice);
		ranges.push(range);
		if (binding.kind != BindingKind.Sampler) {
			native.accesses[native.accessCount] = access;
			native.accessCount += 1;
		}
	}
	try writtenSet(r, setLayout, native.allocation, words, handles, offsets, ranges);
	let rotates = false;
	for (const slice of slices) { rotates = rotates || slice != 0; }
	if (rotates) {
		for (let i = 0; i < offsets.length; i++) { offsets[i] += slices[i]; }
		const second = writtenSet(r, setLayout, native.rotated, words, handles, offsets, ranges);
		if (!second.ok) {
			deallocateSet(r.descriptors, native.allocation, recordingSerial(r.commandQueue));
			return second;
		}
	}
	put(p.bindGroups, id, native);
	return Result.ok(null);
}

// A group that reads a transient buffer gets one set per frame slot, each at that slot's copy.
function writtenSet(
	ref r: VulkanResources,
	setLayout: int32,
	ref allocation: SetAllocation,
	words: Readonly<Span<uint32>>,
	handles: Readonly<Span<uint64>>,
	offsets: Readonly<Span<uint64>>,
	ranges: Readonly<Span<uint64>>,
): Result<void, ResourceError> {
	const allocated = allocateSet(r.descriptors, setLayout, allocation);
	if (allocated != VULKAN_OK) { return Result.err(failure(allocated)); }
	const written = vulkanDescriptorSetWrite(allocation.set, words[0], handles[0], offsets[0], ranges[0], handles.length as uint32);
	if (written != VULKAN_OK) {
		deallocateSet(r.descriptors, allocation, recordingSerial(r.commandQueue));
		return Result.err(failure(written));
	}
	return Result.ok(null);
}

export function destroyBindGroup(ref p: VulkanPipelines, ref r: VulkanResources, id: uint32): void {
	const native = p.bindGroups[slotOf(id)];
	deallocateSet(r.descriptors, native.allocation, recordingSerial(r.commandQueue));
	if (native.rotated.set != 0) { deallocateSet(r.descriptors, native.rotated, recordingSerial(r.commandQueue)); }
	vacate(p.bindGroups, id);
}
