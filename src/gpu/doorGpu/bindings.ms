import {
	createBindGroup,
	getBindGroupLayout,
	setBindGroup,
	setIndexBuffer,
	setVertexBuffer,
} from "../../webgpu/device.ms";
import {
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
} from "../../webgpu/types.ms";
import {
	DOOR_BINDING_INDEX_BUFFER,
	DOOR_BINDING_LENGTH,
	DOOR_BINDING_SAMPLER,
	DOOR_BINDING_VERTEX_BUFFER,
	DOOR_BINDING_VIEW,
} from "../doorWords.ms";
import { stop } from "../stop";
import { BindKey, cacheGroup, cachedGroup } from "./bindGroups";
import { device } from "./device";
import {
	DoorStorageBinding,
	applied,
	current,
	pass,
	screenDropped,
	stopInComputePass,
} from "./openPass";
import { pipelines } from "./pipelines";
import { SAMPLER_BINDING_BASE, SAMPLER_SLOTS, VIEW_SLOTS } from "./slots";
import { countBind, countGroupMade } from "./stats";

function resourceGroup(key: BindKey): GPUBindGroup {
	const held = cachedGroup(key);
	if (held.id != 0) { return held; }
	const record = pipelines[current];
	let descriptor = {
		label: "applyBindings",
		layout: record.pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP),
	} as GPUBindGroupDescriptor;
	let n = 0;
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if ((record.textureMask & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		descriptor.entries[n] = { binding: i, textureView: { id: key.views[i] } };
		n++;
	}
	for (let i = 0; i < SAMPLER_SLOTS; i++) {
		if ((record.samplerMask & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		descriptor.entries[n] = {
			binding: SAMPLER_BINDING_BASE + i,
			sampler: { id: key.samplers[i] },
		};
		n++;
	}
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if ((key.storage & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		descriptor.entries[n] = {
			binding: i,
			buffer: { id: key.views[i] },
			offset: key.offsets[i],
			size: key.sizes[i],
		};
		n++;
	}
	const group = device.createBindGroup(descriptor);
	countGroupMade();
	cacheGroup(key, group);
	return group;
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
		stop("applyBindings descriptor holds " + String(bindings.length) + " of " +
			String(DOOR_BINDING_LENGTH) + " words");
	}
	if (current < 0) { stop("applyBindings before applyPipeline"); }
	for (let i = 0; i < GPU_MAX_VERTEX_BUFFERS; i++) {
		const buffer = bindings[DOOR_BINDING_VERTEX_BUFFER + i];
		const offset = i < vertexOffsets.length ? vertexOffsets[i] : 0;
		if (buffer != 0 && (!applied.valid || buffer != applied.words[i] || offset != applied.offsets[i])) {
			pass.setVertexBuffer(i as int32, { id: buffer }, offset as int64);
			countBind();
		}
		applied.words[i] = buffer;
		applied.offsets[i] = offset;
	}
	const indexBuffer = bindings[DOOR_BINDING_INDEX_BUFFER];
	if (pipelines[current].indexed && (!applied.valid || indexBuffer != applied.words[DOOR_BINDING_INDEX_BUFFER])) {
		pass.setIndexBuffer({ id: indexBuffer }, pipelines[current].indexFormat, 0);
		countBind();
	}
	applied.words[DOOR_BINDING_INDEX_BUFFER] = indexBuffer;
	const textureMask = pipelines[current].textureMask;
	const samplerMask = pipelines[current].samplerMask;
	const storageMask = pipelines[current].storageMask;
	let sameResources = applied.valid;
	for (let i = 0; sameResources && i < VIEW_SLOTS; i++) {
		const at = DOOR_BINDING_VIEW + i;
		const read = (textureMask & ((1 as uint32) << (i as uint32))) != 0;
		if (read && bindings[at] != applied.words[at]) { sameResources = false; }
	}
	for (let i = 0; sameResources && i < SAMPLER_SLOTS; i++) {
		const at = DOOR_BINDING_SAMPLER + i;
		const read = (samplerMask & ((1 as uint32) << (i as uint32))) != 0;
		if (read && bindings[at] != applied.words[at]) { sameResources = false; }
	}
	if (textureMask == 0 && samplerMask == 0 && storageMask == 0) {
		applied.valid = true;
		return;
	}
	for (let i = 0; sameResources && i < VIEW_SLOTS; i++) {
		if ((storageMask & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		sameResources = i < (storage.length as int32) && storage[i].buffer != 0 &&
			storage[i] == applied.storage[i];
	}
	if (sameResources) { return; }
	let key: BindKey = { pipeline: pipelines[current].pipeline.id, storage: storageMask };
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if ((textureMask & ((1 as uint32) << (i as uint32))) != 0) {
			key.views[i] = bindings[DOOR_BINDING_VIEW + i];
		}
	}
	for (let i = 0; i < SAMPLER_SLOTS; i++) {
		if ((samplerMask & ((1 as uint32) << (i as uint32))) != 0) {
			key.samplers[i] = bindings[DOOR_BINDING_SAMPLER + i];
		}
	}
	for (let i = 0; i < VIEW_SLOTS; i++) {
		if ((storageMask & ((1 as uint32) << (i as uint32))) == 0) { continue; }
		if (i >= (storage.length as int32) || storage[i].buffer == 0) {
			stop(`applyBindings holds no buffer for the storage slot ${i} pipeline ` +
				`${pipelines[current].pipeline.id} reads`);
		}
		key.views[i] = storage[i].buffer;
		key.offsets[i] = storage[i].offset;
		key.sizes[i] = storage[i].size;
		applied.storage[i] = storage[i];
	}
	pass.setBindGroup(GPU_RESOURCE_GROUP, resourceGroup(key), []);
	countBind();
	for (let i = DOOR_BINDING_VIEW; i < DOOR_BINDING_LENGTH; i++) { applied.words[i] = bindings[i]; }
	applied.valid = true;
}

test "the binding words of doorWords.ms agree with the slot counts" {
	assert VIEW_SLOTS == DOOR_BINDING_SAMPLER - DOOR_BINDING_VIEW;
	assert SAMPLER_SLOTS == DOOR_BINDING_LENGTH - DOOR_BINDING_SAMPLER;
	assert DOOR_BINDING_INDEX_BUFFER == GPU_MAX_VERTEX_BUFFERS;
}
