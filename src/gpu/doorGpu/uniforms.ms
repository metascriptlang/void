import {
	createBindGroup,
	createBuffer,
	destroy,
	getBindGroupLayout,
	setBindGroup,
	writeBuffer,
} from "../../webgpu/device.ms";
import {
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBindGroupLayout,
	GPUBuffer,
	GPUBufferUsage,
	GPU_UNIFORM_GROUP,
} from "../../webgpu/types.ms";
import { stop } from "../stop";
import { device } from "./device";
import { currentPipeline, pass, screenDropped, stopInComputePass } from "./openPass";
import { pipelines } from "./pipelines";
import { DOOR_UNIFORM_SLOTS, readsSlot } from "./slots";
import { DOOR_STAT_UNIFORM_APPLIES, DOOR_STAT_UNIFORM_RING_BYTES, countStat } from "./stats";

const UNIFORM_RING_FIRST_BYTES: int64 = 64 * 1024;
const UNIFORM_ALIGNMENT: int64 = 256;

export let uniformRing: GPUBuffer = { id: 0 };
let uniformRingBytes: int64 = 0;
let uniformCursor: int64 = 0;
let uniformSlotRings: uint32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
const retiredUniformRings: uint32[] = [];
const retiredUniformGroups: uint32[] = [];
let uniformOffsets: uint32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
// Per slot, which apply last wrote it (counted from 1) and 0 when none has since the pipeline last
// changed: a block applied once stays bound for every draw of that pipeline.
export let uniformStamps: int32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
let uniformStampCounter: int32 = 0;
let dynamicOffsets: uint32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];

export function clearUniformSlots(): void {
	for (let s = 0; s < DOOR_UNIFORM_SLOTS; s++) {
		uniformOffsets[s] = 0;
		uniformStamps[s] = 0;
		uniformSlotRings[s] = 0;
	}
}

function makeUniformRing(size: int64): GPUBuffer {
	return device.createBuffer({
		label: "uniforms",
		size,
		usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
		transient: true,
	});
}

export function openUniforms(): void {
	uniformRingBytes = UNIFORM_RING_FIRST_BYTES;
	uniformRing = makeUniformRing(uniformRingBytes);
	uniformCursor = 0;
	uniformSlotRings = [0, 0, 0, 0, 0, 0, 0, 0];
	retiredUniformRings.length = 0;
	retiredUniformGroups.length = 0;
	uniformStamps = [0, 0, 0, 0, 0, 0, 0, 0];
}

export function doorUniformRingId(): uint32 { return uniformRing.id; }

function growUniformRing(bytes: int64): void {
	let size = uniformRingBytes * 2;
	while (size < bytes) { size = size * 2; }
	retiredUniformRings.push(uniformRing.id);
	uniformRing = makeUniformRing(size);
	uniformRingBytes = size;
	uniformCursor = 0;
}

export function doorStageUniformsOf<T>(data: Readonly<Span<T>>): uint32 {
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (uniformCursor + bytes > uniformRingBytes) { growUniformRing(bytes); }
	device.queue.writeBuffer(uniformRing, uniformCursor, data);
	countStat(DOOR_STAT_UNIFORM_APPLIES, 1);
	const offset = uniformCursor as uint32;
	uniformCursor = (uniformCursor + bytes + (UNIFORM_ALIGNMENT - 1)) & ~(UNIFORM_ALIGNMENT - 1);
	return offset;
}

export function doorUniformGroup(
	layout: GPUBindGroupLayout, mask: uint32, blockBytes: Readonly<Span<int32>>,
): GPUBindGroup {
	return uniformGroupOn(layout, mask, blockBytes, [0, 0, 0, 0, 0, 0, 0, 0]);
}

function uniformGroupOn(
	layout: GPUBindGroupLayout,
	mask: uint32,
	blockBytes: Readonly<Span<int32>>,
	rings: Readonly<Span<uint32>>,
): GPUBindGroup {
	let entries = { label: "uniforms", layout } as GPUBindGroupDescriptor;
	let n = 0;
	for (let slot = 0; slot < DOOR_UNIFORM_SLOTS; slot++) {
		if (!readsSlot(mask, slot)) { continue; }
		const ring: GPUBuffer = { id: rings[slot] != 0 ? rings[slot] : uniformRing.id };
		entries.entries[n] = { binding: slot, buffer: ring, size: blockBytes[slot] as int64 };
		n++;
	}
	return device.createBindGroup(entries);
}

export function doorUniformRingsMixed(mask: uint32, rings: Readonly<Span<uint32>>): boolean {
	for (let slot = 0; slot < DOOR_UNIFORM_SLOTS; slot++) {
		if (!readsSlot(mask, slot)) { continue; }
		if (rings[slot] != 0 && rings[slot] != uniformRing.id) { return true; }
	}
	return false;
}

export function doorUniformGroupThisFrame(
	layout: GPUBindGroupLayout,
	mask: uint32,
	blockBytes: Readonly<Span<int32>>,
	rings: Readonly<Span<uint32>>,
): GPUBindGroup {
	const group = uniformGroupOn(layout, mask, blockBytes, rings);
	retiredUniformGroups.push(group.id);
	return group;
}

export function doorRetireUniformGroup(group: GPUBindGroup): void {
	if (group.id != 0) { retiredUniformGroups.push(group.id); }
}

function currentUniformGroup(): GPUBindGroup {
	const mask = pipelines[currentPipeline].uniformMask;
	const mixed = doorUniformRingsMixed(mask, uniformSlotRings);
	if (!mixed && pipelines[currentPipeline].groupRing == uniformRing.id) {
		return pipelines[currentPipeline].uniformGroup;
	}
	const layout = pipelines[currentPipeline].pipeline.getBindGroupLayout(GPU_UNIFORM_GROUP);
	if (mixed) {
		return doorUniformGroupThisFrame(
			layout, mask, pipelines[currentPipeline].uniformBytes, uniformSlotRings,
		);
	}
	doorRetireUniformGroup(pipelines[currentPipeline].uniformGroup);
	pipelines[currentPipeline].uniformGroup =
		doorUniformGroup(layout, mask, pipelines[currentPipeline].uniformBytes);
	pipelines[currentPipeline].groupRing = uniformRing.id;
	return pipelines[currentPipeline].uniformGroup;
}

export function doorApplyUniformsOf<T>(slot: int32, data: Readonly<Span<T>>): void {
	stopInComputePass("applyUniforms");
	if (screenDropped) { return; }
	if (currentPipeline < 0) { stop("applyUniforms before applyPipeline"); }
	if (slot < 0 || slot >= DOOR_UNIFORM_SLOTS) { stop(`applyUniforms to slot ${slot}`); }
	uniformOffsets[slot] = doorStageUniformsOf(data);
	uniformSlotRings[slot] = uniformRing.id;
	uniformStampCounter++;
	uniformStamps[slot] = uniformStampCounter;
	let n = 0;
	for (let s = 0; s < DOOR_UNIFORM_SLOTS; s++) {
		if (!readsSlot(pipelines[currentPipeline].uniformMask, s)) { continue; }
		dynamicOffsets[n] = uniformOffsets[s];
		n++;
	}
	pass.setBindGroup(GPU_UNIFORM_GROUP, currentUniformGroup(), dynamicOffsets[0..n]);
}

// The stamp of the apply that last wrote `slot` for the current pipeline, 0 when none did: a
// layer that applied a block earlier compares it with the stamp it kept to know the block is
// still the one bound.
export function doorUniformStamp(slot: int32): int32 {
	if (slot < 0 || slot >= DOOR_UNIFORM_SLOTS) { stop(`uniform stamp of slot ${slot}`); }
	return uniformStamps[slot];
}

export function endUniformFrame(): void {
	for (const id of retiredUniformGroups) { ({ id } as GPUBindGroup).destroy(); }
	retiredUniformGroups.length = 0;
	for (const id of retiredUniformRings) { ({ id } as GPUBuffer).destroy(); }
	retiredUniformRings.length = 0;
	uniformSlotRings = [0, 0, 0, 0, 0, 0, 0, 0];
	countStat(DOOR_STAT_UNIFORM_RING_BYTES, uniformCursor);
	uniformCursor = 0;
}
