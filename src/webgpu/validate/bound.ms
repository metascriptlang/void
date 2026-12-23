import {
	GPU_MAX_DYNAMIC_OFFSETS,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../types/constants.ms";
import { GPUIndexFormat } from "../types/names.ms";
import { refuse } from "../types/stop.ms";
import { bindGroupRecords } from "../pool.ms";
import { alive, slotIndex } from "../pool/handles.ms";
import { beginPassRefusal, encoder, markIndexBuffer, markPipeline } from "./encoder.ms";

// What the open pass has set, once for every backend: sokol keeps cur_pass and cur_pip in the
// generic layer (sokol_gfx.h:7707-7721, set at 27307); WebGPU sets vertex buffers and bind groups
// in separate calls where sokol takes them in one, so their ids are kept here too and a backend
// keeps only its native handles.
export struct BoundFacts {
	pipeline: uint32;
	vertexBuffers: uint32[GPU_MAX_VERTEX_BUFFERS];
	vertexOffsets: int64[GPU_MAX_VERTEX_BUFFERS];
	indexBuffer: uint32;
	indexOffset: int64;
	indexFormat: GPUIndexFormat | null;
	bindGroups: uint32[2];
	dynamicOffsets: uint32[GPU_MAX_DYNAMIC_OFFSETS];
	vertexSet: int32;
	groupSet: int32;
	stale: int32;
	vertexLimit: int64;
	instanceLimit: int64;
	indexLimit: int64;
	vertexUsed: int32;
	instanceUsed: int32;
}

export const ASPECT_GROUPS = 1;
export const ASPECT_VERTEX = 2;
export const ASPECT_INDEX = 4;
export const ASPECT_ALL = 7;

export let boundFacts: BoundFacts = { pipeline: 0 };

export function markPipelineSet(pipeline: uint32): void {
	encoder.markPipeline();
	if (boundFacts.pipeline == pipeline) { return; }
	boundFacts.pipeline = pipeline;
	boundFacts.stale = ASPECT_ALL;
}

export function vertexSlotRefusal(slot: int32): string {
	return slot < 0 || slot >= GPU_MAX_VERTEX_BUFFERS
		? `setVertexBuffer slot ${slot} is outside the ${GPU_MAX_VERTEX_BUFFERS} vertex buffer ` +
			"slots"
		: "";
}

export function markVertexSet(slot: int32, buffer: uint32, offset: int64): void {
	refuse(vertexSlotRefusal(slot));
	boundFacts.vertexBuffers[slot] = buffer;
	boundFacts.vertexSet = buffer == 0
		? boundFacts.vertexSet & ~(1 << slot)
		: boundFacts.vertexSet | (1 << slot);
	boundFacts.vertexOffsets[slot] = offset;
	boundFacts.stale |= ASPECT_VERTEX;
}

export function markIndexSet(buffer: uint32, format: GPUIndexFormat, offset: int64): void {
	encoder.markIndexBuffer();
	boundFacts.indexFormat = format;
	boundFacts.indexBuffer = buffer;
	boundFacts.indexOffset = offset;
	boundFacts.stale |= ASPECT_INDEX;
}

// The pass already holds this live group with these offsets, so a set would change nothing
// (Dawn BindGroupTracker::OnSetBindGroup, Bevy TrackedRenderPass::set_bind_group).
export function bindGroupRedundant(
	index: int32,
	bindGroup: uint32,
	dynamicOffsets: Readonly<Span<uint32>>,
): boolean {
	if (
		bindGroup == 0 ||
		boundFacts.bindGroups[index] != bindGroup ||
		!bindGroupRecords.alive(bindGroup)
	) {
		return false;
	}
	if (dynamicOffsets.length == 0) { return true; }
	if (index != GPU_UNIFORM_GROUP) { return false; }
	for (let i = 0; i < (dynamicOffsets.length as int32); i++) {
		if (boundFacts.dynamicOffsets[i] != dynamicOffsets[i]) { return false; }
	}
	return true;
}

export function markBindGroupSet(
	index: int32,
	bindGroup: uint32,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	if (boundFacts.bindGroups[index] != bindGroup) {
		boundFacts.bindGroups[index] = bindGroup;
		boundFacts.stale |= ASPECT_GROUPS;
		boundFacts.groupSet = bindGroup == 0
			? boundFacts.groupSet & ~(1 << index)
			: boundFacts.groupSet | (1 << index);
	}
	if (bindGroup == 0 || index != GPU_UNIFORM_GROUP) { return; }
	const count = bindGroupRecords.slots[bindGroupRecords.slotIndex(bindGroup)].dynamicCount;
	for (let i = 0; i < count; i++) { boundFacts.dynamicOffsets[i] = dynamicOffsets[i]; }
}

export function checkedBeginPass(kind: int32): void {
	refuse(encoder.beginPassRefusal(kind));
	resetBoundFacts();
}

function resetBoundFacts(): void {
	boundFacts.pipeline = 0;
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		boundFacts.vertexBuffers[slot] = 0;
	}
	boundFacts.indexBuffer = 0;
	boundFacts.bindGroups[GPU_UNIFORM_GROUP] = 0;
	boundFacts.bindGroups[GPU_RESOURCE_GROUP] = 0;
	boundFacts.vertexSet = 0;
	boundFacts.groupSet = 0;
	boundFacts.stale = ASPECT_ALL;
}
