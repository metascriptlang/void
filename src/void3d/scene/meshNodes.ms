import { SkinGeometry } from "../skinGeometry";
import { attachSkin } from "../skinPose";
import {
	DrawContext,
	DrawRange,
	MeshId,
	MaterialId,
	HandleError,
	pinMesh,
	pinMaterial,
} from "../draw";
import { Bounds3D } from "../bounds";
import { NodeKind, Transform3D, NodeId3D } from "./node";
import { ItemWrite, MeshInstance } from "./tables";
import { SceneError, Scene3D, meshError, materialError, kindRow, requireOpen } from "./state";
import { validateSkinMesh } from "./skinCheck";
import { newSlot, parentRow, linkChild } from "./tree";

// h3d.scene.Mesh: an object that carries a primitive and a material, and holds both.
//
// Named `addMeshNode` rather than Heaps' `Mesh`, because `draw.ms` already exports
// `addMesh(context: DrawContext, ...)`, and a file that imports both would name two declarations
// `addMesh` (`Duplicate identifier`).
// PENDING3D: mesh-node-name-collision
export function addMeshNode(
	scene: Scene3D,
	parent: NodeId3D | null,
	local: Transform3D,
	mesh: MeshId,
	material: MaterialId,
): Result<NodeId3D, SceneError> {
	const under: int32 = parentRow(scene, parent, "addMeshNode");
	const context: DrawContext = scene.context;
	context.requireOpen("addMeshNode");
	if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
	if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
	const pinnedMesh: Result<int32, HandleError> = pinMesh(context, mesh);
	const pinnedMaterial: Result<int32, HandleError> = pinMaterial(context, material);
	if (!pinnedMesh.ok || !pinnedMaterial.ok) { unreachable; }
	const payload: int32 = scene.meshes.length as int32;
	scene.meshes.push({
		mesh: mesh,
		material: material,
		skinGeometry: null,
		skinPalette: 0,
		range: null,
		morph: null,
		morphPrimitive: 0,
		morphRevision: 0,
		lod: null,
		instances: null,
		instanceBounds: Bounds3D.empty(),
		instanceLocal: Bounds3D.empty(),
		instanceRevision: -1,
		notShadowCaster: false,
		notShadowReceiver: false,
		drawSlot: -1,
		itemWrite: ItemWrite.None,
	});
	const id: NodeId3D = newSlot(scene, NodeKind.Mesh, under, payload, local);
	scene.meshOwners.push(id.index);
	linkChild(scene, under, id.index);
	return Result.ok(id);
}

export function addSkinMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, geometry: SkinGeometry,
	palette: int32, range: DrawRange | null,
): Result<NodeId3D, SceneError> {
	scene.requireOpen("addSkinMeshNode");
	scene.context.requireOpen("addSkinMeshNode");
	const _valid: int32 = try validateSkinMesh(scene, mesh, material, geometry, palette, range);
	const node: NodeId3D = try addMeshNode(scene, parent, local, mesh, material);
	drawWithSkin(scene, node, geometry, palette, range);
	return Result.ok(node);
}

export function drawWithSkin(
	scene: Scene3D, node: NodeId3D, geometry: SkinGeometry, palette: int32,
	range: DrawRange | null,
): void {
	const row: int32 = scene.nodes[node.index].payload;
	scene.meshes[row].skinGeometry = geometry;
	scene.meshes[row].skinPalette = palette;
	scene.meshes[row].range = range;
	geometry.pose.attachSkin();
	scene.skinNodes += 1;
}

export function addOutlineNode(
	scene: Scene3D, id: NodeId3D, material: MaterialId,
): Result<NodeId3D, SceneError> {
	scene.requireOpen("addOutlineNode");
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "addOutlineNode");
	const shown: MeshInstance = scene.meshes[scene.nodes[node].payload];
	if (shown.lod !== null) { return Result.err(SceneError.MeshLod); }
	if (shown.morph !== null || shown.instances !== null) {
		console.log(`void3d: addOutlineNode on node ${node}, which draws morphed or ` +
			"instanced geometry its outline would not follow");
		unreachable;
	}
	const geometry = shown.skinGeometry;
	if (geometry !== null) {
		return addSkinMeshNode(scene, id, Transform3D.identity(), shown.mesh, material, geometry,
			shown.skinPalette, shown.range);
	}
	const child: NodeId3D =
		try addMeshNode(scene, id, Transform3D.identity(), shown.mesh, material);
	scene.meshes[scene.nodes[child.index].payload].range = shown.range;
	return Result.ok(child);
}
