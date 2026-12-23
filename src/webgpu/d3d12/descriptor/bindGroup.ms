import { dx12BufferSrv, dx12BufferUav } from "../d3d12.h";
import { FrameRing, NativeError, checked, stop } from "../frame.ms";
import { Resources } from "../resources.ms";
import { STATE_UNORDERED_ACCESS } from "../tracker.ms";
import {
	BindingKind,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPUShaderStage,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../../types.ms";
import { addressesBinding, entryBytes } from "../../validate.ms";
import { bindGroupRecords, bufferRecords, put, slotOf, vacate } from "../../pool.ms";
import { handleAt } from "./heap.ms";
import { ShaderLayout, TableSlot } from "./rootSignature.ms";
import { Descriptors, GroupNative, NO_DESCRIPTOR, allocateView, retireView } from "./state.ms";

const STATE_CONSTANT_BUFFER: uint32 = 0x1;
const STATE_NON_PIXEL_SHADER_RESOURCE: uint32 = 0x40;
const STATE_PIXEL_SHADER_RESOURCE: uint32 = 0x80;

export struct TableEntries {
	entries: Vec<int32>;
}

@noinline function stopOnMissingEntry(group: int32, slot: TableSlot): never {
	stop(`bind group ${group} has no entry for shader binding ${slot.binding}`);
}

export function tableEntries(layout: ShaderLayout, group: int32, descriptor: GPUBindGroupDescriptor): Vec<TableEntries> {
	let tables: Vec<TableEntries> = [];
	for (const table of layout.tables) {
		let entries: Vec<int32> = [];
		for (const slot of table.slots) {
			let found: int32 = -1;
			for (let e: int32 = 0; e < GPU_MAX_BIND_GROUP_ENTRIES && found < 0; e++) {
				const entry: GPUBindGroupEntry = descriptor.entries[e];
				const used = entry.buffer.id != 0 || entry.textureView.id != 0 || entry.sampler.id != 0;
				if (used && addressesBinding(group, entry.binding, slot.binding, slot.kind)) { found = e; }
			}
			if (found < 0) { stopOnMissingEntry(group, slot); }
			entries.push(found);
		}
		tables.push({ entries: entries });
	}
	return tables;
}

function compactIndex(descriptor: GPUBindGroupDescriptor, e: int32): int32 {
	let compact: int32 = 0;
	for (let i: int32 = 0; i < e; i++) {
		const entry: GPUBindGroupEntry = descriptor.entries[i];
		if (entry.buffer.id != 0 || entry.textureView.id != 0 || entry.sampler.id != 0) { compact += 1; }
	}
	return compact;
}

function uniformsOf(ref r: Resources, ref native: GroupNative, layout: ShaderLayout, id: uint32, descriptor: GPUBindGroupDescriptor): void {
	const record = bindGroupRecords.record(id);
	for (const uniform of layout.uniforms) {
		let found: int32 = -1;
		for (let e: int32 = 0; e < GPU_MAX_BIND_GROUP_ENTRIES && found < 0; e++) {
			const entry: GPUBindGroupEntry = descriptor.entries[e];
			if (entry.buffer.id != 0 && addressesBinding(GPU_UNIFORM_GROUP, entry.binding, uniform.binding, BindingKind.Uniform)) { found = e; }
		}
		if (found < 0) { stop(`bind group ${GPU_UNIFORM_GROUP} has no entry for uniform binding ${uniform.binding}`); }
		const entry: GPUBindGroupEntry = descriptor.entries[found];
		const b = bufferRecords.slotIndex(entry.buffer.id);
		native.uniforms.push({
			buffer: entry.buffer.id,
			address: r.buffers[b].address + (entry.offset as uint64),
			dynamicIndex: record.dynamicIndex[compactIndex(descriptor, found)],
		});
		native.uses.push({ buffer: entry.buffer.id, view: 0, state: STATE_CONSTANT_BUFFER });
	}
}

function readState(stage: int32): uint32 {
	return stage == (GPUShaderStage.FRAGMENT as int32) ? STATE_PIXEL_SHADER_RESOURCE : STATE_NON_PIXEL_SHADER_RESOURCE;
}

// HLSL declares every storage buffer as a StructuredBuffer of its element struct, so the view carries the
// element's std430 size as its stride (D3D12: a structured buffer view needs DXGI_FORMAT_UNKNOWN and a
// StructureByteStride, and a raw view under a StructuredBuffer declaration reads every element at byte 0).
function storageBufferView(ref d: Descriptors, ref r: Resources, entry: GPUBindGroupEntry, isWritable: boolean, stride: int32): Result<int32, NativeError> {
	if (stride <= 0 || entry.offset % stride != 0) {
		stop(`storage buffer binding ${entry.binding} at offset ${entry.offset} is not a multiple of its ${stride} byte element`);
	}
	const b = bufferRecords.slotIndex(entry.buffer.id);
	const bytes = entryBytes(entry, bufferRecords.slots[b].size) as uint64;
	const index = try allocateView(d);
	const handle = handleAt(d.views, index);
	const native = r.buffers[b].native;
	const offset = entry.offset as uint64;
	try checked(isWritable ? dx12BufferUav(d.device, native, offset, bytes, stride as uint32, handle) : dx12BufferSrv(d.device, native, offset, bytes, stride as uint32, handle));
	return Result.ok(index);
}

function slotDescriptor(ref d: Descriptors, ref r: Resources, ref owned: int32[GPU_MAX_BIND_GROUP_ENTRIES], slot: TableSlot, e: int32, entry: GPUBindGroupEntry): Result<int32, NativeError> {
	return match (slot.kind) {
		BindingKind.Texture => Result.ok(viewDescriptor(d, entry, false)),
		BindingKind.StorageTexture => Result.ok(viewDescriptor(d, entry, true)),
		BindingKind.Sampler => Result.ok(d.samplerNatives[samplerSlot(entry)]),
		BindingKind.StorageBuffer => {
			if (owned[e] == NO_DESCRIPTOR) { owned[e] = try storageBufferView(d, r, entry, slot.writable, slot.stride); }
			return Result.ok(owned[e]);
		},
		BindingKind.Uniform => stopOnTableUniform(slot),
	};
}

@noinline function stopOnTableUniform(slot: TableSlot): never {
	stop(`uniform binding ${slot.binding} reached a descriptor table; group ${GPU_UNIFORM_GROUP} binds it as a root constant buffer view`);
}

function samplerSlot(entry: GPUBindGroupEntry): int32 {
	if (entry.sampler.id == 0) { stop(`bind group entry ${entry.binding} needs a sampler`); }
	return slotOf(entry.sampler.id);
}

function viewDescriptor(ref d: Descriptors, entry: GPUBindGroupEntry, unordered: boolean): int32 {
	if (entry.textureView.id == 0) { stop(`bind group entry ${entry.binding} needs a texture view`); }
	const view = d.viewNatives[slotOf(entry.textureView.id)];
	const index = unordered ? view.unordered : view.shaderResource;
	if (index == NO_DESCRIPTOR) {
		stop(`texture view ${entry.textureView.id} of bind group entry ${entry.binding} has no ${unordered ? "unordered access (STORAGE_BINDING, one mip)" : "shader resource (TEXTURE_BINDING)"} view`);
	}
	return index;
}

function tablesOf(ref d: Descriptors, ref r: Resources, ref native: GroupNative, layout: ShaderLayout, descriptor: GPUBindGroupDescriptor): Result<void, NativeError> {
	const entries = tableEntries(layout, GPU_RESOURCE_GROUP, descriptor);
	let owned: int32[GPU_MAX_BIND_GROUP_ENTRIES] = [NO_DESCRIPTOR];
	for (let e: int32 = 0; e < GPU_MAX_BIND_GROUP_ENTRIES; e++) { owned[e] = NO_DESCRIPTOR; }
	let states: uint32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	for (let t: int32 = 0; t < layout.tables.length; t++) {
		const table = layout.tables[t];
		let descriptors: Vec<int32> = [];
		for (let i: int32 = 0; i < table.slots.length; i++) {
			const slot = table.slots[i];
			const e = entries[t].entries[i];
			const entry: GPUBindGroupEntry = descriptor.entries[e];
			descriptors.push(try slotDescriptor(d, r, owned, slot, e, entry));
			if (slot.kind != BindingKind.Sampler) { states[e] |= slot.writable ? STATE_UNORDERED_ACCESS : readState(table.stage); }
		}
		native.tables.push({ descriptors: descriptors, generation: 0, gpu: 0 });
	}
	for (let e: int32 = 0; e < GPU_MAX_BIND_GROUP_ENTRIES; e++) {
		if (owned[e] != NO_DESCRIPTOR) { native.owned.push(owned[e]); }
		if (states[e] == 0) { continue; }
		const entry: GPUBindGroupEntry = descriptor.entries[e];
		native.uses.push({ buffer: entry.buffer.id, view: entry.textureView.id, state: states[e] });
	}
	return Result.ok(null);
}

export function createGroup(ref d: Descriptors, ref r: Resources, id: uint32, layout: ShaderLayout, descriptor: GPUBindGroupDescriptor): Result<void, NativeError> {
	let native: GroupNative = { uniforms: [], tables: [], owned: [], uses: [] };
	const group = bindGroupRecords.record(id).group;
	if (group == GPU_UNIFORM_GROUP) {
		uniformsOf(r, native, layout, id, descriptor);
	} else {
		try tablesOf(d, r, native, layout, descriptor);
	}
	put(d.groups, id, native);
	return Result.ok(null);
}

export function destroyGroup(ref d: Descriptors, ref ring: FrameRing, id: uint32): void {
	for (const index of d.groups[slotOf(id)].owned) { retireView(d, ring, index); }
	vacate(d.groups, id);
}
