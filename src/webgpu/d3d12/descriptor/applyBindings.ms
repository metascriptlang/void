import {
	dx12DescriptorsGather,
	dx12SetDescriptorHeaps,
	dx12SetRootConstantBufferView,
	dx12SetRootDescriptorTable,
	dx12SetRootSignature,
} from "../d3d12.h";
import { FrameRing, NativeError, checked, stop } from "../frame.ms";
import { Resources, useBuffer } from "../resources.ms";
import { transitionRange } from "../tracker.ms";
import { GPU_RESOURCE_GROUP, GPU_UNIFORM_GROUP } from "../../types.ms";
import { bindGroupRecords, bufferRecords, textureRecords, viewRecords } from "../../pool.ms";
import { DescriptorHeap, handleAt } from "./heap.ms";
import { PipelineLayout, ShaderLayout } from "./rootSignature.ms";
import { Descriptors, GroupNative, GroupTable, GroupUse } from "./state.ms";
import { DescriptorStats, RING_FULL, VisibleHeap, allocate, switchVisible } from "./visibleHeap.ms";

export function setGroup(
	ref d: Descriptors,
	index: int32,
	id: uint32,
	offsets: Readonly<Span<uint32>>,
): void {
	d.bound.groups[index] = id;
	d.bound.dirty[index] = true;
	if (index == GPU_UNIFORM_GROUP) {
		for (let i: int32 = 0; i < offsets.length; i++) { d.bound.offsets[i] = offsets[i]; }
	}
}

struct Counts {
	views: int32;
	samplers: int32;
}

function tableCounts(this native: GroupNative, layout: ShaderLayout): Counts {
	let counts: Counts = { views: 0, samplers: 0 };
	for (let t: int32 = 0; t < layout.tables.length; t++) {
		const count = native.tables[t].descriptors.length as int32;
		if (layout.tables[t].samplers) { counts.samplers += count; } else { counts.views += count; }
	}
	return counts;
}

function placeTable(
	device: uint64,
	ref visible: VisibleHeap,
	source: DescriptorHeap,
	ref stats: DescriptorStats,
	ref table: GroupTable,
	serial: uint64,
): Result<boolean, NativeError> {
	if (table.generation == visible.generation) { return Result.ok(true); }
	const count = table.descriptors.length as int32;
	const first = allocate(visible.ring, count, serial);
	if (first == RING_FULL) { return Result.ok(false); }
	try checked(dx12DescriptorsGather(
		device,
		count as uint32,
		visible.heap.handleAt(first),
		source.start,
		source.increment as uint32,
		table.descriptors[0],
		visible.heap.heapType as int32,
	));
	table.gpu = visible.heap.gpu + (first as uint64) * (visible.heap.increment as uint64);
	table.generation = visible.generation;
	stats.tableCopies += 1;
	stats.descriptorCopies += count;
	return Result.ok(true);
}

struct HeapsFull {
	views: boolean;
	samplers: boolean;
}

function placeTables(
	ref d: Descriptors,
	g: int32,
	layout: ShaderLayout,
	serial: uint64,
): Result<HeapsFull, NativeError> {
	let full: HeapsFull = { views: false, samplers: false };
	for (let t: int32 = 0; t < layout.tables.length; t++) {
		if (layout.tables[t].samplers) {
			if (full.samplers) { continue; }
			const placed = try placeTable(
				d.device,
				d.visibleSamplers,
				d.samplers,
				d.stats,
				d.groups[g].tables[t],
				serial,
			);
			full.samplers = !placed;
		} else {
			if (full.views) { continue; }
			const placed = try placeTable(
				d.device,
				d.visibleViews,
				d.views.heap,
				d.stats,
				d.groups[g].tables[t],
				serial,
			);
			full.views = !placed;
		}
	}
	return Result.ok(full);
}

function useGroup(
	d: Descriptors,
	ref r: Resources,
	ring: FrameRing,
	uses: Readonly<Span<GroupUse>>,
): void {
	for (const used of uses) {
		if (used.buffer != 0) {
			const b = bufferRecords.slotIndex(used.buffer);
			useBuffer(r, used.buffer, b, used.state);
			r.buffers[b].lastUse = ring.recording();
		}
		if (used.view != 0) {
			const view = d.viewNatives[viewRecords.slotIndex(used.view)];
			transitionRange(
				r.tracker,
				r.textures[textureRecords.slotIndex(view.texture)].tracked,
				used.state,
				view.range,
			);
		}
	}
}

@noinline function stopOnUnsetGroup(index: int32): never {
	stop(`the pipeline reads bind group ${index}, which is not set`);
}

function applyUniforms(
	d: Descriptors,
	ref r: Resources,
	ring: FrameRing,
	layout: PipelineLayout,
): Result<void, NativeError> {
	const id = d.bound.groups[GPU_UNIFORM_GROUP];
	if (id == 0) { stopOnUnsetGroup(GPU_UNIFORM_GROUP); }
	const g = bindGroupRecords.slotIndex(id);
	const compute = layout.shader.compute ? 1 : 0;
	for (let u: int32 = 0; u < d.groups[g].uniforms.length; u++) {
		const uniform = d.groups[g].uniforms[u];
		const base = r.buffers[bufferRecords.slotIndex(uniform.buffer)].frameBase(ring);
		const address = uniform.address + base + (d.bound.offsets[uniform.dynamicIndex] as uint64);
		try checked(dx12SetRootConstantBufferView(ring.list, compute, u as uint32, address));
	}
	useGroup(d, r, ring, d.groups[g].uses);
	return Result.ok(null);
}

function applyTables(
	ref d: Descriptors,
	ref r: Resources,
	ref ring: FrameRing,
	layout: PipelineLayout,
): Result<void, NativeError> {
	const id = d.bound.groups[GPU_RESOURCE_GROUP];
	if (id == 0) { stopOnUnsetGroup(GPU_RESOURCE_GROUP); }
	const g = bindGroupRecords.slotIndex(id);
	const serial = ring.recording();
	const full = try placeTables(d, g, layout.shader, serial);
	if (full.views || full.samplers) {
		const all = d.groups[g].tableCounts(layout.shader);
		if (full.views) { try switchVisible(d.device, ring, d.visibleViews, d.stats, all.views); }
		if (full.samplers) {
			try switchVisible(d.device, ring, d.visibleSamplers, d.stats, all.samplers);
		}
		d.stats.heapSwitches += 1;
		d.heapsSet = false;
		const again = try placeTables(d, g, layout.shader, serial);
		if (again.views || again.samplers) {
			stop("a shader-visible heap sized for a bind group did not hold it");
		}
	}
	if (!d.heapsSet) {
		try checked(dx12SetDescriptorHeaps(
			ring.list,
			d.visibleViews.heap.native,
			d.visibleSamplers.heap.native,
		));
		d.heapsSet = true;
	}
	const compute = layout.shader.compute ? 1 : 0;
	const first = layout.shader.uniforms.length as int32;
	for (let t: int32 = 0; t < layout.shader.tables.length; t++) {
		try checked(dx12SetRootDescriptorTable(
			ring.list,
			compute,
			(first + t) as uint32,
			d.groups[g].tables[t].gpu,
		));
	}
	useGroup(d, r, ring, d.groups[g].uses);
	return Result.ok(null);
}

export function applyBindings(
	ref d: Descriptors,
	ref r: Resources,
	ref ring: FrameRing,
	layout: PipelineLayout,
): Result<void, NativeError> {
	if (layout.signature == 0) {
		stop("a draw or dispatch reached a pipeline with no d3d12 root signature");
	}
	if (d.bound.signature != layout.signature) {
		try checked(dx12SetRootSignature(
			ring.list,
			layout.shader.compute ? 1 : 0,
			layout.signature,
		));
		d.bound.signature = layout.signature;
		d.bound.dirty[GPU_UNIFORM_GROUP] = true;
		d.bound.dirty[GPU_RESOURCE_GROUP] = true;
	}
	if (d.bound.dirty[GPU_UNIFORM_GROUP] && layout.shader.uniforms.length > 0) {
		try applyUniforms(d, r, ring, layout);
	}
	d.bound.dirty[GPU_UNIFORM_GROUP] = false;
	if (d.bound.dirty[GPU_RESOURCE_GROUP] && layout.shader.tables.length > 0) {
		try applyTables(d, r, ring, layout);
	}
	d.bound.dirty[GPU_RESOURCE_GROUP] = false;
	return Result.ok(null);
}
