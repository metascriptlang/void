import { DrawContext } from "../draw/context";
import { MaterialId, hasMaterial } from "../draw/handles";
import { NodeKind, Transform3D, NodeId3D } from "./node";
import { MeshInstance } from "./tables";
import { SceneError, Scene3D, kindRow, materialError, requireOpen } from "./state";
import { addMeshNode, addSkinMeshNode } from "./meshNodes";
import { setMeshRange } from "./meshSettings";
import { addMorphMeshNode, addSkinMorphMeshNode } from "./morphNodes";

export function addOutlineNode(
	scene: Scene3D, id: NodeId3D, material: MaterialId,
): Result<NodeId3D, SceneError> {
	scene.requireOpen("addOutlineNode");
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "addOutlineNode");
	const shown: MeshInstance = scene.meshes[scene.nodes[node].payload];
	if (shown.lod !== null) { return Result.err(SceneError.MeshLod); }
	if (shown.instances !== null) {
		console.log(`void3d: addOutlineNode on node ${node}, which draws instanced geometry its ` +
			"outline would not follow");
		unreachable;
	}
	const geometry = shown.skinGeometry;
	const morph = shown.morph;
	if (morph !== null) {
		const context: DrawContext = scene.context;
		if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
		const still: Transform3D = Transform3D.identity();
		const added = geometry === null
			? addMorphMeshNode(
				scene, id, still, shown.morphBase, material, morph, shown.morphPrimitive)
			: addSkinMorphMeshNode(scene, id, still, shown.morphBase, material, geometry,
				shown.skinPalette, shown.range, morph, shown.morphPrimitive);
		if (!added.ok) { return Result.err(SceneError.SkinMesh); }
		if (geometry === null) {
			const ranged: Result<void, SceneError> = setMeshRange(scene, added.value, shown.range);
			if (!ranged.ok) { return Result.err(ranged.error); }
		}
		return Result.ok(added.value);
	}
	if (geometry !== null) {
		return addSkinMeshNode(scene, id, Transform3D.identity(), shown.mesh, material, geometry,
			shown.skinPalette, shown.range);
	}
	const child: NodeId3D =
		try addMeshNode(scene, id, Transform3D.identity(), shown.mesh, material);
	scene.meshes[scene.nodes[child.index].payload].range = shown.range;
	return Result.ok(child);
}
