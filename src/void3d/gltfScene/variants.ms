import { GltfData } from "../gltf";
import { Scene3D, NodeId3D, isLive, setMaterialOf, setMeshOf, setReceiveShadows } from "../scene";
import { GltfSceneError } from "./error";
import { GltfMeshBinding, GltfNodeBinding } from "./bindings";
import { unlitMesh } from "./meshMaterials";

// KHR_materials_variants: every node the variant changes shows its material, and every other its own;
// `variant` null shows the document as it loaded. How many nodes changed what they show.
export function showGltfVariant(
	scene: Scene3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
	mapped: GltfNodeBinding,
	variant: string | null,
): Result<int32, GltfSceneError> {
	if (bindings.length != data.meshes.length || mapped.nodes.length != data.nodes.length) {
		return Result.err(GltfSceneError.BadMeshBinding);
	}
	let changed: int32 = 0;
	for (let index = 0; index < data.nodes.length; index++) {
		const node: NodeId3D = mapped.nodes[index];
		if (data.nodes[index].variants.length == 0 || !isLive(scene, node)) { continue; }
		let mesh: int32 = data.nodes[index].mesh;
		for (const shown of data.nodes[index].variants) {
			if (shown.variant == variant) { mesh = shown.mesh; }
		}
		if (mesh < 0 || mesh >= bindings.length) { return Result.err(GltfSceneError.InvalidData); }
		if (!setMeshOf(scene, node, bindings[mesh].mesh).ok ||
			!setMaterialOf(scene, node, bindings[mesh].material).ok) {
			return Result.err(GltfSceneError.SceneRefused);
		}
		setReceiveShadows(scene, node, !unlitMesh(data, mesh));
		changed++;
	}
	return Result.ok(changed);
}
