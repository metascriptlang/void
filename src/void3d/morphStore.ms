// The morphs of one device in storage buffers: a mesh's target offsets once, in slabs no larger than
// a shader can bind, a run of weights a morph, and the descriptor an instance names, so instances of
// one mesh batch whatever their weights. The reference's descriptor also names last frame's weights,
// for motion vectors.

import { hasDevice, largestStorageBinding } from "../gpu/feature";
import { MorphPrimitiveData } from "./morphGeometry";
import {
	StoredRows, giveRun, hasRoom, markWritten, releaseBuffer, storedRows, takeRun, upload,
} from "./storedRows";

// A target's offsets of one vertex: position, normal and tangent, each on a 16-byte boundary.
export const MORPH_OFFSET_FLOATS: int32 = 12;
// The first weight's row, the first offset's row, the mesh's vertices and its targets.
export const MORPH_DESCRIPTOR_WORDS: int32 = 4;
// An instance names its descriptor in a float32, which holds integers exactly up to 2^24.
export const MAX_MORPH_DESCRIPTORS: int32 = 1 << 24;
const MAX_MORPH_OFFSETS: int32 = 0x7fffffff / MORPH_OFFSET_FLOATS;
const MIN_SLAB_ROWS: int32 = 4096;
const MAX_MORPH_WEIGHTS: int32 = 1 << 30;

// One buffer of offsets. An object, as SkinJoints is: msc refuses `ref slabs[i]` where the callee
// can reach a spawn that moves an array, as every buffer call does on Vulkan
// (~/metascript/.inbox/compiler/2026-12-23-moving-a-callees-own-local-into-a-spawn-makes-every-ref-element-argument-refused.md).
export interface MorphSlab {
	offsets: StoredRows<float32>;
}

export struct MorphStore {
	slabs: Vec<MorphSlab>;
	weights: StoredRows<float32>;
	descriptors: StoredRows<uint32>;
}

// Where a mesh's offsets sit: a run of rows of one slab.
export struct StoredOffsets {
	slab: int32;
	first: int32;
	count: int32;
}

export struct MorphDescriptor {
	firstWeight: int32;
	firstOffset: int32;
	vertexCount: int32;
	targetCount: int32;
}

export function empty(this typeof MorphStore): MorphStore {
	return {
		slabs: [],
		weights: storedRows("morph weights", 1, 1024, MAX_MORPH_WEIGHTS, 0.0 as float32),
		descriptors: storedRows(
			"morph descriptors", MORPH_DESCRIPTOR_WORDS, 256, MAX_MORPH_DESCRIPTORS, 0 as uint32),
	};
}

// The most rows of one slab a shader binds on the device set up now.
export function mostSlabRows(): int32 {
	if (!hasDevice()) { return MAX_MORPH_OFFSETS; }
	const rowBytes: int64 = (MORPH_OFFSET_FLOATS as int64) * (sizeof(float32) as int64);
	return Math.min(largestStorageBinding() / rowBytes, MAX_MORPH_OFFSETS as int64) as int32;
}

// Stores the primitive's offsets target by target, each target's vertices in order. Null for a
// primitive no slab holds, which only the CPU can deform.
export function storeOffsets(
	ref store: MorphStore, primitive: Readonly<MorphPrimitiveData>, slabRows: int32 = mostSlabRows(),
): StoredOffsets | null {
	const count: int32 = (primitive.targetVertexXyz.length as int32) / 9;
	if (count > slabRows) { return null; }
	let slab: int32 = 0;
	while (slab < store.slabs.length && !store.slabs[slab].offsets.hasRoom(count)) { slab++; }
	if (slab == store.slabs.length) {
		store.slabs.push({ offsets: storedRows(
			"morph offsets", MORPH_OFFSET_FLOATS, MIN_SLAB_ROWS, slabRows, 0.0 as float32) });
	}
	const first: int32 = store.slabs[slab].offsets.takeRun(count);
	for (let vector = 0; vector < count * 3; vector++) {
		const at: int32 = first * MORPH_OFFSET_FLOATS + vector * 4;
		for (let axis = 0; axis < 3; axis++) {
			store.slabs[slab].offsets.values[at + axis] = primitive.targetVertexXyz[vector * 3 + axis];
		}
	}
	store.slabs[slab].offsets.markWritten(first, count);
	return { slab, first, count };
}

export function freeOffsets(ref store: MorphStore, stored: StoredOffsets): void {
	store.slabs[stored.slab].offsets.giveRun(stored.first, stored.count);
}

export function writeWeights(
	ref store: MorphStore, first: int32, weights: Readonly<Span<float32>>,
): void {
	store.weights.markWritten(first, weights.length as int32);
	for (let i = 0; i < weights.length; i++) { store.weights.values[first + i] = weights[i]; }
}

export function storeDescriptor(ref store: MorphStore, named: MorphDescriptor): int32 {
	const row: int32 = store.descriptors.takeRun(1);
	const at: int32 = row * MORPH_DESCRIPTOR_WORDS;
	store.descriptors.values[at] = named.firstWeight as uint32;
	store.descriptors.values[at + 1] = named.firstOffset as uint32;
	store.descriptors.values[at + 2] = named.vertexCount as uint32;
	store.descriptors.values[at + 3] = named.targetCount as uint32;
	store.descriptors.markWritten(row, 1);
	return row;
}

// Before the frame's first pass, so a slab nobody has rows in can let go of its buffer here.
export function uploadMorphs(ref store: MorphStore): int64 {
	let written: int64 = store.weights.upload() + store.descriptors.upload();
	for (let slab = 0; slab < store.slabs.length; slab++) {
		if (store.slabs[slab].offsets.count == 0) {
			store.slabs[slab].offsets.releaseBuffer();
			store.slabs[slab].offsets.values = [];
			continue;
		}
		written += store.slabs[slab].offsets.upload();
	}
	return written;
}

export function releaseMorphs(ref store: MorphStore): void {
	for (let slab = 0; slab < store.slabs.length; slab++) { store.slabs[slab].offsets.releaseBuffer(); }
	store.weights.releaseBuffer();
	store.descriptors.releaseBuffer();
}
