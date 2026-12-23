// The morphs of one device in three storage buffers: a mesh's target offsets once, a run of weights
// a morph, and the descriptor an instance names, so instances of one mesh batch whatever their
// weights. The reference's descriptor also names last frame's weights, for motion vectors.

import { MorphPrimitiveData } from "./morphGeometry";
import { StoredRows, storedRows, markWritten, releaseBuffer, takeRun, upload } from "./storedRows";

// A target's offsets of one vertex: position, normal and tangent, each on a 16-byte boundary.
export const MORPH_OFFSET_FLOATS: int32 = 12;
// The first weight's row, the first offset's row, the mesh's vertices and its targets.
export const MORPH_DESCRIPTOR_WORDS: int32 = 4;
// An instance names its descriptor in a float32, which holds integers exactly up to 2^24.
export const MAX_MORPH_DESCRIPTORS: int32 = 1 << 24;
const MAX_MORPH_OFFSETS: int32 = 0x7fffffff / MORPH_OFFSET_FLOATS;
const MAX_MORPH_WEIGHTS: int32 = 1 << 30;

export struct MorphStore {
	offsets: StoredRows<float32>;
	weights: StoredRows<float32>;
	descriptors: StoredRows<uint32>;
}

export struct MorphDescriptor {
	firstWeight: int32;
	firstOffset: int32;
	vertexCount: int32;
	targetCount: int32;
}

export function empty(this typeof MorphStore): MorphStore {
	return {
		offsets: storedRows(
			"morph offsets", MORPH_OFFSET_FLOATS, 4096, MAX_MORPH_OFFSETS, 0.0 as float32),
		weights: storedRows("morph weights", 1, 1024, MAX_MORPH_WEIGHTS, 0.0 as float32),
		descriptors: storedRows(
			"morph descriptors", MORPH_DESCRIPTOR_WORDS, 256, MAX_MORPH_DESCRIPTORS, 0 as uint32),
	};
}

// The first row of the primitive's offsets: target by target, each target's vertices in order.
export function storeOffsets(
	ref store: MorphStore, primitive: Readonly<MorphPrimitiveData>,
): int32 {
	const count: int32 = (primitive.targetVertexXyz.length as int32) / 9;
	const first: int32 = store.offsets.takeRun(count);
	for (let vector = 0; vector < count * 3; vector++) {
		const at: int32 = first * MORPH_OFFSET_FLOATS + vector * 4;
		for (let axis = 0; axis < 3; axis++) {
			store.offsets.values[at + axis] = primitive.targetVertexXyz[vector * 3 + axis];
		}
	}
	store.offsets.markWritten(first, count);
	return first;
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

export function uploadMorphs(ref store: MorphStore): int64 {
	return store.offsets.upload() + store.weights.upload() + store.descriptors.upload();
}

export function releaseMorphs(ref store: MorphStore): void {
	store.offsets.releaseBuffer();
	store.weights.releaseBuffer();
	store.descriptors.releaseBuffer();
}
