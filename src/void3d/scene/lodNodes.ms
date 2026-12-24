import { Vec3 } from "../../math/math3d";
import { SkinGeometry } from "../skinGeometry";
import { DrawContext } from "../draw/context";
import { elementCount } from "../draw/gpuMesh";
import { MeshId, MaterialId } from "../draw/handles";
import { DrawRange } from "../draw/item";
import { MeshLod, MeshLodRanges, MeshLodPick } from "../meshLod";
import { boundingSphereRadius, center } from "../bounds";
import { NodeKind, Transform3D, NodeId3D } from "./node";
import { SceneError, Scene3D, meshError, payloadRow, requireOpen } from "./state";
import { validateSkinNode } from "./skinCheck";
import { addMeshNode, addSkinMeshNode } from "./meshNodes";

export function addLodMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, config: Readonly<MeshLod>, ranges: Readonly<MeshLodRanges>,
	slot: int32,
): Result<NodeId3D, SceneError> {
	scene.requireOpen("addLodMeshNode");
	scene.context.requireOpen("addLodMeshNode");
	const pick: MeshLodPick = try lodPickOf(scene.context, mesh, config, ranges, slot);
	const first = try firstRange(pick);
	const node: NodeId3D = try addMeshNode(scene, parent, local, mesh, material);
	const row: int32 = scene.nodes[node.index].payload;
	scene.meshes[row].range = first;
	scene.meshes[row].lod = pick;
	return Result.ok(node);
}

export function addLodSkinMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, geometry: SkinGeometry, palette: int32,
	config: Readonly<MeshLod>, ranges: Readonly<MeshLodRanges>, slot: int32,
): Result<NodeId3D, SceneError> {
	scene.requireOpen("addLodSkinMeshNode");
	scene.context.requireOpen("addLodSkinMeshNode");
	const pick: MeshLodPick = try lodPickOf(scene.context, mesh, config, ranges, slot);
	const _valid: int32 =
		try validateSkinNode(scene, mesh, material, geometry, palette, null, pick);
	const first = try firstRange(pick);
	const node: NodeId3D =
		try addSkinMeshNode(scene, parent, local, mesh, material, geometry, palette, first);
	scene.meshes[scene.nodes[node.index].payload].lod = pick;
	return Result.ok(node);
}

function firstRange(pick: Readonly<MeshLodPick>): Result<DrawRange, SceneError> {
	const first = pick.ranges.rangeAt(pick.material, 0);
	if (!first.ok) { return Result.err(SceneError.MeshLod); }
	return Result.ok({ base: first.value.base, count: first.value.count });
}

function lodPickOf(
	context: DrawContext, mesh: MeshId, config: Readonly<MeshLod>,
	ranges: Readonly<MeshLodRanges>, slot: int32,
): Result<MeshLodPick, SceneError> {
	if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
	if (config.lodCount != ranges.lodCount ||
		context.meshes[mesh.index].elementCount() != ranges.elementCount) {
		return Result.err(SceneError.MeshLod);
	}
	const first = ranges.rangeAt(slot, 0);
	if (!first.ok) { return Result.err(SceneError.MeshLod); }
	if (!config.select(0.0).ok) { return Result.err(SceneError.MeshLod); }
	return Result.ok({
		config: { ...config, thresholds: [...config.thresholds] },
		ranges: { ...ranges, ranges: [...ranges.ranges] },
		material: slot,
		boundsCenter: context.meshData[mesh.index].bounds.center(),
		boundsRadius: context.meshData[mesh.index].bounds.boundingSphereRadius() as float64,
		sphereShared: false,
		forcedLod: -1,
		inheritLod: false,
	});
}

// The sphere, in the mesh's own space, a LOD node picks its level by in place of its mesh's: meshes
// given one sphere change level together.
export function setLodSphere(
	scene: Scene3D, id: NodeId3D, center: Vec3, radius: float64,
): Result<void, SceneError> {
	const lod = scene.meshes[scene.payloadRow(id, NodeKind.Mesh, "setLodSphere")].lod;
	if (lod === null || !(radius >= 0.0) || !Number.isFinite(radius)) {
		return Result.err(SceneError.MeshLod);
	}
	lod.boundsCenter = center;
	lod.boundsRadius = radius;
	lod.sphereShared = true;
	return Result.ok(null);
}

export function setForcedLod(scene: Scene3D, id: NodeId3D, level: int32): Result<void, SceneError> {
	const lod = scene.meshes[scene.payloadRow(id, NodeKind.Mesh, "setForcedLod")].lod;
	if (lod === null || level < -1) { return Result.err(SceneError.MeshLod); }
	lod.forcedLod = level;
	return Result.ok(null);
}

export function setInheritLod(
	scene: Scene3D, id: NodeId3D, inherit: boolean,
): Result<void, SceneError> {
	const lod = scene.meshes[scene.payloadRow(id, NodeKind.Mesh, "setInheritLod")].lod;
	if (lod === null) { return Result.err(SceneError.MeshLod); }
	lod.inheritLod = inherit;
	scene.structureChanged = true;
	return Result.ok(null);
}
