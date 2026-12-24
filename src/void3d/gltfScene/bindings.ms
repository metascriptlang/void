import { MorphData } from "../morphGeometry";
import { MeshId, MaterialId } from "../draw";
import { SkinShape } from "../skinGeometry";
import { NodeId3D, SceneMorph } from "../scene";

export struct GltfMeshBinding {
	skinMesh: MeshId | null;
	skinMaterial: MaterialId | null;
	// The skin mesh's bind shape, shared by every instance; without it each builds its own.
	skinShape: SkinShape | null;
	// The morph whose first primitive this is, over the skin meshes of its primitives: one for every
	// instance, so that they draw the targets of one mesh.
	skinMorph: Readonly<MorphData> | null;
	mesh: MeshId;
	material: MaterialId;
}

// The scene light standing for `light` of the document, one a glTF node that has it.
export struct GltfLightNode {
	light: int32;
	node: NodeId3D;
}

// `morphs[i]` is glTF node i's shared morph state when its mesh has morph targets, else null.
export struct GltfNodeBinding {
	nodes: Vec<NodeId3D>;
	count: int32;
	morphs: Vec<SceneMorph | null>;
	lights: Vec<GltfLightNode>;
}
