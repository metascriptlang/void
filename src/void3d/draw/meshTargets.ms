// The morph targets of a mesh in storage, as the reference keeps them with the mesh asset
// (bevy_render mesh/allocator.rs): stored for the first node that morphs the mesh, gone with it.

import { Bounds3D } from "../bounds";
import { MorphData } from "../morphGeometry";
import { StoredOffsets } from "../morphStore";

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
