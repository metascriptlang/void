import { stop } from "../stop";
import { DrawContext } from "../draw/context";
import { elementCount } from "../draw/gpuMesh";
import { MeshId, MaterialId } from "../draw/handles";
import { DrawRange } from "../draw/item";
import { pinMaterial, unpinMaterial } from "../draw/materials";
import { pinMesh, unpinMesh } from "../draw/meshHolders";
import { logicalElementCount } from "../draw/meshes";
import { boundingSphereRadius, center } from "../bounds";
import { Vec4 } from "../../math/math3d";
import { NodeKind, NodeId3D } from "./node";
import { SceneError, Scene3D, meshError, materialError, kindRow } from "./state";
import { validateSkinNode, validateSkinMesh } from "./skinCheck";
import { stopOnPinTaken } from "./pins";
import { takesInstances } from "./instances";
import { markItemDirty } from "./changes";
import { placeMorph } from "./morphPath";

// The node pins `mesh` and unpins the one it showed, unless that one was freed already; pinning
// first keeps a mesh swapped for itself alive.
export function setMeshOf(scene: Scene3D, id: NodeId3D, mesh: MeshId): Result<int32, SceneError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setMeshOf");
	const context: DrawContext = scene.context;
	context.requireOpen("setMeshOf");
	const row: int32 = scene.nodes[node].payload;
	const shown: MeshId = scene.meshes[row].mesh;
	if (scene.meshes[row].morph !== null) {
		stop("setMeshOf on a morph node, whose targets move the mesh it was added with");
	}
	const lod = scene.meshes[row].lod;
	if (lod !== null && (!context.hasMesh(mesh) ||
		context.meshes[mesh.index].elementCount() != lod.ranges.elementCount)) {
		return Result.err(SceneError.MeshLod);
	}
	const geometry = scene.meshes[row].skinGeometry;
	if (geometry !== null) {
		const _valid: int32 = try validateSkinNode(scene, mesh, scene.meshes[row].material,
			geometry, scene.meshes[row].skinPalette, scene.meshes[row].range, lod);
	}
	const range = scene.meshes[row].range;
	if (geometry === null && lod === null && range !== null && context.hasMesh(mesh) &&
		!rangeFits(context, mesh, range)) {
		return Result.err(SceneError.DrawRange);
	}
	const holds: boolean = context.hasMesh(shown);
	if (holds && context.meshPinned(shown) < 1) { stopOnPinTaken("setMeshOf"); }
	if (!pinMesh(context, mesh).ok) { return Result.err(meshError(context, mesh)); }
	if (holds && !unpinMesh(context, shown).ok) { unreachable; }
	scene.meshes[row].mesh = mesh;
	scene.meshes[row].morphBase = mesh;
	if (lod !== null && !lod.sphereShared) {
		lod.boundsCenter = context.meshData[mesh.index].bounds.center();
		lod.boundsRadius = context.meshData[mesh.index].bounds.boundingSphereRadius() as float64;
	}
	scene.markItemDirty(node);
	return Result.ok(node);
}

export function setMaterialOf(
	scene: Scene3D, id: NodeId3D, material: MaterialId,
): Result<int32, SceneError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setMaterialOf");
	const context: DrawContext = scene.context;
	context.requireOpen("setMaterialOf");
	const row: int32 = scene.nodes[node].payload;
	const shown: MaterialId = scene.meshes[row].material;
	if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
	if (scene.meshes[row].instances !== null && !takesInstances(context, material)) {
		stopOnRowlessMaterial(node);
	}
	const geometry = scene.meshes[row].skinGeometry;
	if (geometry !== null) {
		const _valid: int32 = try validateSkinNode(scene, scene.meshes[row].morphBase, material,
			geometry, scene.meshes[row].skinPalette, scene.meshes[row].range,
			scene.meshes[row].lod);
	}
	const holds: boolean = context.hasMaterial(shown);
	if (holds && context.materialPinned(shown) < 1) { stopOnPinTaken("setMaterialOf"); }
	if (!pinMaterial(context, material).ok) { unreachable; }
	if (holds && !unpinMaterial(context, shown).ok) { unreachable; }
	scene.meshes[row].material = material;
	placeMorph(scene, row);
	scene.markItemDirty(node);
	return Result.ok(node);
}

// h3d.mat.Material's castShadows and receiveShadows for one mesh node: `false` keeps the node out
// of the shadow pass, or out of the shadow lookup, while its material stays shared with nodes that
// keep both. `true` leaves the choice to the material.
export function setCastShadows(scene: Scene3D, id: NodeId3D, cast: boolean): void {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setCastShadows");
	scene.meshes[scene.nodes[node].payload].notShadowCaster = !cast;
	scene.markItemDirty(node);
}

export function setReceiveShadows(scene: Scene3D, id: NodeId3D, receive: boolean): void {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setReceiveShadows");
	scene.meshes[scene.nodes[node].payload].notShadowReceiver = !receive;
	scene.markItemDirty(node);
}

// Multiplies one mesh node's vertex colours, as h3d.shader.ColorMult does one instance's of a
// MeshBatch: the nodes that share a mesh and a material still draw at once. Null is white. Its
// alpha counts at a cutout's threshold, in the shadow too.
export function setMeshColor(scene: Scene3D, id: NodeId3D, color: Vec4 | null): void {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setMeshColor");
	const row: int32 = scene.nodes[node].payload;
	if (scene.meshes[row].instances !== null) {
		stop(`setMeshColor on instanced node ${node}, whose rows hold their colours`);
	}
	scene.meshes[row].color = color;
	placeMorph(scene, row);
	scene.markItemDirty(node);
}

function rangeFits(context: DrawContext, mesh: MeshId, range: DrawRange): boolean {
	const total: int32 = context.logicalElementCount(mesh.index);
	return range.base >= 0 && range.count >= 0 && range.base <= total &&
		range.count <= total - range.base;
}

// h3d.scene.Mesh's primitive range for a node whose LOD does not own it: `null` draws the whole
// mesh. A skin node's range passes the skin's own checks.
export function setMeshRange(
	scene: Scene3D, id: NodeId3D, range: DrawRange | null,
): Result<void, SceneError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setMeshRange");
	const context: DrawContext = scene.context;
	context.requireOpen("setMeshRange");
	const row: int32 = scene.nodes[node].payload;
	if (scene.meshes[row].lod !== null) { return Result.err(SceneError.MeshLod); }
	const mesh: MeshId = scene.meshes[row].morphBase;
	if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
	const geometry = scene.meshes[row].skinGeometry;
	if (geometry !== null) {
		const _valid: int32 = try validateSkinMesh(scene, mesh, scene.meshes[row].material,
			geometry, scene.meshes[row].skinPalette, range);
	} else if (range !== null && !rangeFits(context, mesh, range)) {
		return Result.err(SceneError.DrawRange);
	}
	scene.meshes[row].range = range;
	placeMorph(scene, row);
	scene.markItemDirty(node);
	return Result.ok(null);
}

function stopOnRowlessMaterial(node: int32): void {
	stop(`setMaterialOf on instanced node ${node} with a program that reads no ` +
		"instance rows; setMeshInstances(null) first");
}
