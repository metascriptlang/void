import {
	getBindGroupLayout,
	setBindGroup,
	setIndexBuffer,
	setVertexBuffer,
} from "../../webgpu/device.ms";
import { GPU_MAX_VERTEX_BUFFERS, GPU_RESOURCE_GROUP } from "../../webgpu/types.ms";
import {
	DOOR_BINDING_INDEX_BUFFER,
	DOOR_BINDING_LENGTH,
	DOOR_BINDING_SAMPLER,
	DOOR_BINDING_VERTEX_BUFFER,
	DOOR_BINDING_VIEW,
} from "../doorWords.ms";
import { stop } from "../stop";
import { BindKey, cachedGroup, makeGroup } from "./bindGroups";
import {
	DoorStorageBinding,
	applied,
	currentPipeline,
	pass,
	screenDropped,
	stopInComputePass,
} from "./openPass";
import { pipelines } from "./pipelines";
import { DOOR_SAMPLER_SLOTS, DOOR_VIEW_SLOTS, readsSlot } from "./slots";
import { countBind } from "./stats";
import { BufferId, NO_BUFFER } from "../handles";

function bindVertexBuffers(
	bindings: Readonly<Span<uint32>>, vertexOffsets: Readonly<Span<int32>>,
): void {
	for (let i = 0; i < GPU_MAX_VERTEX_BUFFERS; i++) {
		const buffer = bindings[DOOR_BINDING_VERTEX_BUFFER + i];
		const offset = i < vertexOffsets.length ? vertexOffsets[i] : 0;
		const held = applied.valid && buffer == applied.words[i] && offset == applied.offsets[i];
		if (buffer != 0 && !held) {
			pass.setVertexBuffer(i, { id: buffer }, offset as int64);
			countBind();
		}
		applied.words[i] = buffer;
		applied.offsets[i] = offset;
	}
}

function bindIndexBuffer(buffer: BufferId): void {
	const held = applied.valid && buffer == applied.words[DOOR_BINDING_INDEX_BUFFER];
	if (pipelines[currentPipeline].indexed && !held) {
		pass.setIndexBuffer({ id: buffer }, pipelines[currentPipeline].indexFormat, 0);
		countBind();
	}
	applied.words[DOOR_BINDING_INDEX_BUFFER] = buffer;
}

function holdsResources(
	bindings: Readonly<Span<uint32>>,
	storage: Readonly<Span<DoorStorageBinding>>,
	textureMask: uint32,
	samplerMask: uint32,
	storageMask: uint32,
): boolean {
	if (!applied.valid) { return false; }
	for (let i = 0; i < DOOR_VIEW_SLOTS; i++) {
		const at = DOOR_BINDING_VIEW + i;
		if (readsSlot(textureMask, i) && bindings[at] != applied.words[at]) { return false; }
	}
	for (let i = 0; i < DOOR_SAMPLER_SLOTS; i++) {
		const at = DOOR_BINDING_SAMPLER + i;
		if (readsSlot(samplerMask, i) && bindings[at] != applied.words[at]) { return false; }
	}
	for (let i = 0; i < DOOR_VIEW_SLOTS; i++) {
		if (!readsSlot(storageMask, i)) { continue; }
		const same = i < (storage.length as int32) && storage[i].buffer != NO_BUFFER &&
			storage[i] == applied.storage[i];
		if (!same) { return false; }
	}
	return true;
}

function bindResources(
	bindings: Readonly<Span<uint32>>,
	storage: Readonly<Span<DoorStorageBinding>>,
	textureMask: uint32,
	samplerMask: uint32,
	storageMask: uint32,
): void {
	let key: BindKey = { pipeline: pipelines[currentPipeline].pipeline.id, storage: storageMask };
	for (let i = 0; i < DOOR_VIEW_SLOTS; i++) {
		if (readsSlot(textureMask, i)) { key.views[i] = bindings[DOOR_BINDING_VIEW + i]; }
	}
	for (let i = 0; i < DOOR_SAMPLER_SLOTS; i++) {
		if (readsSlot(samplerMask, i)) { key.samplers[i] = bindings[DOOR_BINDING_SAMPLER + i]; }
	}
	for (let i = 0; i < DOOR_VIEW_SLOTS; i++) {
		if (!readsSlot(storageMask, i)) { continue; }
		if (i >= (storage.length as int32) || storage[i].buffer == NO_BUFFER) {
			stop(`applyBindings holds no buffer for the storage slot ${i} pipeline ` +
				`${pipelines[currentPipeline].pipeline.id} reads`);
		}
		key.views[i] = storage[i].buffer;
		key.offsets[i] = storage[i].offset;
		key.sizes[i] = storage[i].size;
		applied.storage[i] = storage[i];
	}
	let group = cachedGroup(key);
	if (group.id == 0) {
		const layout = pipelines[currentPipeline].pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP);
		group = makeGroup(key, "applyBindings", layout, textureMask, samplerMask);
	}
	pass.setBindGroup(GPU_RESOURCE_GROUP, group, []);
	countBind();
}

// `vertexOffsets` are sokol's vertex_buffer_offsets, in bytes.
export function doorApplyBindings(
	bindings: Readonly<Span<uint32>>,
	vertexOffsets: Readonly<Span<int32>>,
): void {
	doorApplyStorageBindings(bindings, vertexOffsets, []);
}

// `storage[slot]` fills each storage slot the applied program reads; a storage slot takes no view.
export function doorApplyStorageBindings(
	bindings: Readonly<Span<uint32>>,
	vertexOffsets: Readonly<Span<int32>>,
	storage: Readonly<Span<DoorStorageBinding>>,
): void {
	stopInComputePass("applyBindings");
	if (screenDropped) { return; }
	if (bindings.length < DOOR_BINDING_LENGTH) {
		stop(`applyBindings descriptor holds ${bindings.length} of ${DOOR_BINDING_LENGTH} words`);
	}
	if (currentPipeline < 0) { stop("applyBindings before applyPipeline"); }
	bindVertexBuffers(bindings, vertexOffsets);
	bindIndexBuffer(bindings[DOOR_BINDING_INDEX_BUFFER] as BufferId);
	const textureMask = pipelines[currentPipeline].textureMask;
	const samplerMask = pipelines[currentPipeline].samplerMask;
	const storageMask = pipelines[currentPipeline].storageMask;
	if ((textureMask | samplerMask | storageMask) == 0) {
		applied.valid = true;
		return;
	}
	if (holdsResources(bindings, storage, textureMask, samplerMask, storageMask)) { return; }
	bindResources(bindings, storage, textureMask, samplerMask, storageMask);
	for (let i = DOOR_BINDING_VIEW; i < DOOR_BINDING_LENGTH; i++) {
		applied.words[i] = bindings[i];
	}
	applied.valid = true;
}

test "the binding words of doorWords.ms agree with the slot counts" {
	assert DOOR_VIEW_SLOTS == DOOR_BINDING_SAMPLER - DOOR_BINDING_VIEW;
	assert DOOR_SAMPLER_SLOTS == DOOR_BINDING_LENGTH - DOOR_BINDING_SAMPLER;
	assert DOOR_BINDING_INDEX_BUFFER == GPU_MAX_VERTEX_BUFFERS;
}
