// The morph targets of a mesh in storage, as the reference keeps them with the mesh asset
// (bevy_render mesh/allocator.rs): stored for the first node that morphs the mesh, gone with it.

import { Bounds3D } from "../bounds";
import { offsetBoxes } from "../morphCover";
import { MorphData } from "../morphGeometry";
import { StoredOffsets, freeOffsets, storeOffsets } from "../morphStore";
import { DrawContext } from "./context";

export interface MeshTargets {
	readonly data: Readonly<MorphData>;
	readonly primitive: int32;
	readonly stored: StoredOffsets;
	// The box of offsets of each target.
	readonly boxes: Vec<Bounds3D>;
}

// How one mesh node draws morphed on the GPU: the descriptor its instance row names, the slab that
// descriptor's offsets are in, and the box its weights move the mesh within, in the mesh's space.
export interface MorphInstance {
	readonly descriptor: int32;
	readonly slab: int32;
	bounds: Bounds3D;
}

// The targets of mesh `index` once stored. Null when no slab holds them, or when the mesh holds
// those of other morph data.
export function targetsOf(
	context: DrawContext, index: int32, data: Readonly<MorphData>, primitive: int32,
): MeshTargets | null {
	const held = context.meshTargets[index];
	if (held !== null) {
		return held.data === data && held.primitive == primitive ? held : null;
	}
	const stored = storeOffsets(context.morphs, data.primitives[primitive]);
	if (stored === null) { return null; }
	const targets: MeshTargets = {
		data, primitive, stored, boxes: offsetBoxes(data.primitives[primitive], data.targetCount),
	};
	context.meshTargets[index] = targets;
	return targets;
}

export function dropTargets(context: DrawContext, index: int32): void {
	const held = context.meshTargets[index];
	if (held === null) { return; }
	freeOffsets(context.morphs, held.stored);
	context.meshTargets[index] = null;
}
