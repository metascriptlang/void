import { declares, vertexLayoutOf } from "../gpu3d";
import { SkinGeometry } from "../skinGeometry";
import { attachSkin } from "../skinPose";
import { stride, vertexCount, isIndexed, indexCount } from "../meshData";
import {
	DrawContext,
	DrawRange,
	MeshId,
	MaterialId,
	HandleError,
	pinMesh,
	pinMaterial,
} from "../draw";
import { MeshLodPick } from "../meshLod";
import { Bounds3D } from "../bounds";
import { NodeKind, Transform3D, NodeId3D } from "./node";
import { ItemWrite, MeshInstance } from "./tables";
import { SceneError, Scene3D, kindRow, requireOpen } from "./state";
import { newSlot, parentRow, linkChild } from "./tree";

export function meshError(context: DrawContext, mesh: MeshId): SceneError {
	return context.issuedMesh(mesh) ? SceneError.StaleMesh : SceneError.ForeignMesh;
}

export function materialError(context: DrawContext, material: MaterialId): SceneError {
	return context.issuedMaterial(material) ? SceneError.StaleMaterial : SceneError.ForeignMaterial;
}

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

export function validateSkinNode(
	scene: Scene3D, mesh: MeshId, material: MaterialId, geometry: Readonly<SkinGeometry>,
	palette: int32, range: DrawRange | null, lod: Readonly<MeshLodPick> | null,
): Result<int32, SceneError> {
	if (lod === null) { return validateSkinMesh(scene, mesh, material, geometry, palette, range); }
	let total: int32 = 0;
	for (let level = 0; level < lod.ranges.lodCount; level++) {
		const levelRange = lod.ranges.rangeAt(lod.material, level);
		if (!levelRange.ok) { return Result.err(SceneError.MeshLod); }
		total = try validateSkinMesh(scene, mesh, material, geometry, palette,
			{ base: levelRange.value.base, count: levelRange.value.count });
	}
	return Result.ok(total);
}

export function validateSkinMesh(
	scene: Scene3D, mesh: MeshId, material: MaterialId,
	geometry: Readonly<SkinGeometry>, palette: int32, range: DrawRange | null,
): Result<int32, SceneError> {
	const context = scene.context;
	if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
	if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
	if (geometry.pose.scene.serial != scene.serial) { return Result.err(SceneError.ForeignSkin); }
	if (palette < 0 || palette >= geometry.pose.palettes.length) {
		return Result.err(SceneError.SkinPalette);
	}
	const key = context.materials[material.index].program;
	if (!geometry.shape.source.validIndexStorage() ||
		!context.meshData[mesh.index].validIndexStorage()) {
		return Result.err(SceneError.SkinMesh);
	}
	const count: int32 = geometry.shape.source.vertexCount();
	const total: int32 = context.meshes[mesh.index].elementCount();
	if (!key.skinned || !declares(key) || !geometry.shape.source.hasSkin ||
		context.meshes[mesh.index].layout != vertexLayoutOf(key) ||
		context.meshes[mesh.index].vertexCount != count ||
		context.meshes[mesh.index].isIndexed() != geometry.shape.source.isIndexed() ||
		count < 1 ||
		geometry.shape.source.vertices.length != count * geometry.shape.source.stride() ||
		geometry.shape.influences.joints.length != count * 4 ||
		geometry.shape.influences.weights.length != count * 4 ||
		context.meshData[mesh.index].vertices.length != geometry.shape.source.vertices.length ||
		context.meshData[mesh.index].indexCount() != geometry.shape.source.indexCount() ||
		context.meshes[mesh.index].index32 != (geometry.shape.source.wideIndices !== null) ||
		context.meshData[mesh.index].hasSkin != geometry.shape.source.hasSkin ||
		context.meshData[mesh.index].hasUvs != geometry.shape.source.hasUvs ||
		context.meshData[mesh.index].hasTangents != geometry.shape.source.hasTangents ||
		context.meshData[mesh.index].hasUvB != geometry.shape.source.hasUvB ||
		total != (geometry.shape.source.isIndexed() ? geometry.shape.source.indexCount() : count)) {
		return Result.err(SceneError.SkinMesh);
	}
	const base: int32 = range === null ? 0 : range.base;
	const elements: int32 = range === null ? total : range.count;
	if (base < 0 || elements < 0 || base % 3 != 0 || elements % 3 != 0 ||
		base > total || elements > total - base) { return Result.err(SceneError.DrawRange); }
	for (let i = 0; i < geometry.shape.source.vertices.length; i++) {
		if (context.meshData[mesh.index].vertices[i] != geometry.shape.source.vertices[i]) {
			return Result.err(SceneError.SkinMesh);
		}
	}
	for (let i = 0; i < geometry.shape.source.indexCount(); i++) {
		if (context.meshData[mesh.index].indexAt(i) != geometry.shape.source.indexAt(i)) {
			return Result.err(SceneError.SkinMesh);
		}
	}
	const stride: int32 = geometry.shape.source.stride();
	for (let element = base; element < base + elements; element++) {
		const sourceIndex: uint32 = geometry.shape.source.isIndexed()
			? geometry.shape.source.indexAt(element) : (element as uint32);
		if (sourceIndex >= (count as uint32)) { return Result.err(SceneError.SkinMesh); }
		const vertex: int32 = sourceIndex as int32;
		for (let influence = 0; influence < 4; influence++) {
			const at: int32 = vertex * 4 + influence;
			if (geometry.shape.source.vertices[vertex * stride + stride - 4 + influence] !=
				geometry.shape.influences.weights[at]) {
				return Result.err(SceneError.SkinMesh);
			}
			if (geometry.shape.influences.weights[at] == 0) { continue; }
			const slot: float32 =
				geometry.shape.source.vertices[vertex * stride + stride - 8 + influence];
			if (!Number.isFinite(slot) || slot < 0 ||
				slot >= geometry.pose.palettes[palette].joints.length || Math.floor(slot) != slot ||
				geometry.pose.palettes[palette].joints[slot as int32] !=
				geometry.shape.influences.joints[at]) {
				return Result.err(SceneError.SkinMesh);
			}
		}
	}
	return Result.ok(total);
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
	const row: int32 = scene.nodes[node.index].payload;
	scene.meshes[row].skinGeometry = geometry;
	scene.meshes[row].skinPalette = palette;
	scene.meshes[row].range = range;
	geometry.pose.attachSkin();
	scene.skinNodes += 1;
	return Result.ok(node);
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
