import { createBindGroup, destroy, getBindGroupLayout } from "../../webgpu/device.ms";
import {
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBindGroupLayout,
	GPUComputePipeline,
	GPU_RESOURCE_GROUP,
} from "../../webgpu/types.ms";
import { device } from "./device";
import { forgetApplied } from "./openPass";
import {
	DOOR_SAMPLER_BINDING_BASE,
	DOOR_SAMPLER_SLOTS,
	DOOR_VIEW_SLOTS,
	readsSlot,
} from "./slots";
import { countGroupMade } from "./stats";
import { SamplerId } from "../handles";

const BIND_GROUP_CACHE: int32 = 1024;

export struct BindKey {
	pipeline: uint32;
	views: uint32[DOOR_VIEW_SLOTS];
	samplers: uint32[DOOR_SAMPLER_SLOTS];
	storage: uint32;
	offsets: int64[DOOR_VIEW_SLOTS];
	sizes: int64[DOOR_VIEW_SLOTS];
}

struct BindEntry {
	key: BindKey;
	group: GPUBindGroup;
	nextOfHash: int32;
	usedBefore: int32;
	usedAfter: int32;
}

let bindCache: Vec<BindEntry> = [];
let bindHeads: Vec<int32> = [];
let oldestBind: int32 = -1;
let newestBind: int32 = -1;

export function forgetBindGroups(): void {
	bindCache.length = 0;
	bindHeads.length = 0;
	oldestBind = -1;
	newestBind = -1;
}

function sameKey(a: BindKey, b: BindKey): boolean {
	if (a.pipeline != b.pipeline) { return false; }
	for (let i = 0; i < DOOR_VIEW_SLOTS; i++) {
		if (a.views[i] != b.views[i]) { return false; }
	}
	for (let i = 0; i < DOOR_SAMPLER_SLOTS; i++) {
		if (a.samplers[i] != b.samplers[i]) { return false; }
	}
	if (a.storage != b.storage) { return false; }
	if (a.storage == 0) { return true; }
	for (let i = 0; i < DOOR_VIEW_SLOTS; i++) {
		if (a.offsets[i] != b.offsets[i] || a.sizes[i] != b.sizes[i]) { return false; }
	}
	return true;
}

function keyHash(key: BindKey): int32 {
	let h: uint32 = key.pipeline * 2654435761;
	for (let i = 0; i < DOOR_VIEW_SLOTS; i++) { h = (h ^ key.views[i]) * 16777619; }
	for (let i = 0; i < DOOR_SAMPLER_SLOTS; i++) { h = (h ^ key.samplers[i]) * 16777619; }
	for (let i = 0; i < DOOR_VIEW_SLOTS && key.storage != 0; i++) {
		h = (h ^ (key.offsets[i] as uint32)) * 16777619;
		h = (h ^ (key.sizes[i] as uint32)) * 16777619;
	}
	return (h & ((BIND_GROUP_CACHE - 1) as uint32)) as int32;
}

function linkNewest(at: int32): void {
	bindCache[at].usedBefore = newestBind;
	bindCache[at].usedAfter = -1;
	if (newestBind >= 0) { bindCache[newestBind].usedAfter = at; } else { oldestBind = at; }
	newestBind = at;
}

function unlinkUse(at: int32): void {
	const before = bindCache[at].usedBefore;
	const after = bindCache[at].usedAfter;
	if (before >= 0) { bindCache[before].usedAfter = after; } else { oldestBind = after; }
	if (after >= 0) { bindCache[after].usedBefore = before; } else { newestBind = before; }
}

function unlinkHash(at: int32): void {
	const head = keyHash(bindCache[at].key);
	if (bindHeads[head] == at) {
		bindHeads[head] = bindCache[at].nextOfHash;
		return;
	}
	let before = bindHeads[head];
	while (bindCache[before].nextOfHash != at) { before = bindCache[before].nextOfHash; }
	bindCache[before].nextOfHash = bindCache[at].nextOfHash;
}

// The group made for `key`, id 0 when none was.
export function cachedGroup(key: BindKey): GPUBindGroup {
	if (bindHeads.length == 0) {
		for (let i = 0; i < BIND_GROUP_CACHE; i++) { bindHeads.push(-1); }
	}
	for (let at = bindHeads[keyHash(key)]; at >= 0; at = bindCache[at].nextOfHash) {
		if (!sameKey(bindCache[at].key, key)) { continue; }
		if (at != newestBind) {
			unlinkUse(at);
			linkNewest(at);
		}
		return bindCache[at].group;
	}
	return { id: 0 };
}

// bgfx's StateCacheLru (renderer.h:578-600 @0d1856c): keys of one hash live side by side, and a
// full cache gives up the group used longest ago.
function cacheGroup(key: BindKey, group: GPUBindGroup): void {
	let at = bindCache.length as int32;
	if (at == BIND_GROUP_CACHE) {
		at = oldestBind;
		unlinkUse(at);
		unlinkHash(at);
		bindCache[at].group.destroy();
		forgetApplied();
	}
	const head = keyHash(key);
	const entry: BindEntry = {
		key, group, nextOfHash: bindHeads[head], usedBefore: -1, usedAfter: -1,
	};
	if (at == (bindCache.length as int32)) {
		bindCache.push(entry);
	} else {
		bindCache[at] = entry;
	}
	bindHeads[head] = at;
	linkNewest(at);
}

// `textures` are the view slots of `key` that hold a view; its storage slots hold a buffer.
export function makeGroup(
	key: BindKey, label: string, layout: GPUBindGroupLayout, textures: uint32, samplers: uint32,
): GPUBindGroup {
	let descriptor = { label, layout } as GPUBindGroupDescriptor;
	let n = 0;
	for (let i = 0; i < DOOR_VIEW_SLOTS; i++) {
		if (readsSlot(key.storage, i)) {
			descriptor.entries[n] = {
				binding: i,
				buffer: { id: key.views[i] },
				offset: key.offsets[i],
				size: key.sizes[i],
			};
			n++;
		} else if (readsSlot(textures, i)) {
			descriptor.entries[n] = { binding: i, textureView: { id: key.views[i] } };
			n++;
		}
	}
	for (let i = 0; i < DOOR_SAMPLER_SLOTS; i++) {
		if (!readsSlot(samplers, i)) { continue; }
		descriptor.entries[n] = {
			binding: DOOR_SAMPLER_BINDING_BASE + i,
			sampler: { id: key.samplers[i] },
		};
		n++;
	}
	const group = device.createBindGroup(descriptor);
	countGroupMade();
	cacheGroup(key, group);
	return group;
}

export function doorStorageGroup(
	pipeline: GPUComputePipeline,
	buffers: uint32,
	views: uint32,
	samplerSlots: uint32,
	resources: Readonly<Span<uint32>>,
	offsets: Readonly<Span<int64>>,
	sizes: Readonly<Span<int64>>,
	samplers: Readonly<Span<SamplerId>>,
): GPUBindGroup {
	let key: BindKey = { pipeline: pipeline.id, storage: buffers };
	for (let i = 0; i < DOOR_VIEW_SLOTS; i++) {
		if (readsSlot(buffers | views, i)) { key.views[i] = resources[i]; }
		if (!readsSlot(buffers, i)) { continue; }
		if (i < offsets.length) { key.offsets[i] = offsets[i]; }
		if (i < sizes.length) { key.sizes[i] = sizes[i]; }
	}
	for (let i = 0; i < DOOR_SAMPLER_SLOTS; i++) {
		if (readsSlot(samplerSlots, i)) { key.samplers[i] = samplers[i]; }
	}
	const held = cachedGroup(key);
	if (held.id != 0) { return held; }
	const layout = pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP);
	return makeGroup(key, "applyComputeBindings", layout, views, samplerSlots);
}
