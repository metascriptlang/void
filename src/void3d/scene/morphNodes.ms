import { SkinGeometry } from "../skinGeometry";
import {
	MorphData,
	MorphGeometry,
	MorphGeometryError,
	bind as bindMorphGeometry,
	publishMorphGeometry,
} from "../morphGeometry";
import { DrawRange, MeshId, MaterialId, VertexStorage } from "../draw";
import { SceneError, Scene3D, requireOpen } from "./state";
import { Transform3D, NodeId3D } from "./node";
import { SceneMorph } from "./tables";
import { laidOutAlike, sameIndices } from "./meshMatch";
import { validateSkinMesh } from "./skinCheck";
import { addMeshNode, drawWithSkin } from "./meshNodes";

export enum MorphNodeError {
	StaleMesh,
	ForeignMesh,
	StaleMaterial,
	ForeignMaterial,
	Mesh,
	Skin,
	SkinMesh,
	Primitive,
	Unpublished,
	Scene,
}

// Weights start published, so a node never draws the base by accident.
export function bindSceneMorph(
	data: Readonly<MorphData>, weights: Readonly<Span<float32>>,
): Result<SceneMorph, MorphGeometryError> {
	let geometry = try MorphGeometry.bindMorphGeometry(data);
	const _published: int32 = try publishMorphGeometry(geometry, weights);
	return Result.ok({ geometry: move geometry });
}

// Publishes a new revision; the scene mirrors it at its next refresh, collect or pick.
export function setMorphWeights(
	morph: SceneMorph, weights: Readonly<Span<float32>>,
): Result<int32, MorphGeometryError> {
	return publishMorphGeometry(morph.geometry, weights);
}

function validateMorphMesh(
	scene: Scene3D, mesh: MeshId, material: MaterialId, morph: SceneMorph, primitive: int32,
	skinned: boolean,
): Result<int32, MorphNodeError> {
	const context = scene.context;
	if (!context.hasMesh(mesh)) {
		return Result.err(context.issuedMesh(mesh)
			? MorphNodeError.StaleMesh : MorphNodeError.ForeignMesh);
	}
	if (!context.hasMaterial(material)) {
		return Result.err(context.issuedMaterial(material)
			? MorphNodeError.StaleMaterial : MorphNodeError.ForeignMaterial);
	}
	if (primitive < 0 || primitive >= (morph.geometry.meshes.length as int32)) {
		return Result.err(MorphNodeError.Primitive);
	}
	if (!morph.geometry.ready) { return Result.err(MorphNodeError.Unpublished); }
	const index: int32 = mesh.index;
	if (context.meshData[index].hasSkin != skinned ||
		morph.geometry.meshes[primitive].hasSkin != skinned) {
		return Result.err(MorphNodeError.Skin);
	}
	if (context.meshStorage[index] == VertexStorage.Immutable ||
		context.meshHolders[index] != 1 || context.meshPins[index] != 0 ||
		!laidOutAlike(context.meshData[index], morph.geometry.meshes[primitive]) ||
		!sameIndices(context.meshData[index], morph.geometry.meshes[primitive])) {
		return Result.err(MorphNodeError.Mesh);
	}
	return Result.ok(index);
}

// `mesh` must be a private dynamic mesh (draw.ms addDynamicMeshData) held once by the caller;
// the node takes that hold and lets go of it, with its pin, when it is removed.
export function addMorphMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, morph: SceneMorph, primitive: int32,
): Result<NodeId3D, MorphNodeError> {
	scene.requireOpen("addMorphMeshNode");
	scene.context.requireOpen("addMorphMeshNode");
	const _valid: int32 = try validateMorphMesh(scene, mesh, material, morph, primitive, false);
	const added: Result<NodeId3D, SceneError> = addMeshNode(scene, parent, local, mesh, material);
	if (!added.ok) { return Result.err(MorphNodeError.Scene); }
	const node: NodeId3D = added.value;
	drawWithMorph(scene, node, morph, primitive);
	return Result.ok(node);
}

function drawWithMorph(
	scene: Scene3D, node: NodeId3D, morph: SceneMorph, primitive: int32,
): void {
	const row: int32 = scene.nodes[node.index].payload;
	scene.meshes[row].morph = morph;
	scene.meshes[row].morphPrimitive = primitive;
	scene.morphNodes += 1;
}

// A morph node whose private dynamic mesh has the skin layout: the CPU deforms the primitive by
// the weights, the GPU skins that by the palette, and the skin geometry that bounds, culls and
// picks the node skins the same morphed vertices (glTF 2.0 section 3.7.3.3: morph targets,
// then skin).
// Every part of one skin mesh holds a mesh of its own, since a node holds its mesh once.
export function addSkinMorphMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, geometry: SkinGeometry,
	palette: int32, range: DrawRange | null, morph: SceneMorph, primitive: int32,
): Result<NodeId3D, MorphNodeError> {
	scene.requireOpen("addSkinMorphMeshNode");
	scene.context.requireOpen("addSkinMorphMeshNode");
	const _valid: int32 = try validateMorphMesh(scene, mesh, material, morph, primitive, true);
	const skin: Result<int32, SceneError> =
		validateSkinMesh(scene, mesh, material, geometry, palette, range);
	if (!skin.ok) { return Result.err(MorphNodeError.SkinMesh); }
	if (morph.geometry.meshes[primitive].vertices.length != geometry.shape.source.vertices.length) {
		return Result.err(MorphNodeError.SkinMesh);
	}
	const added: Result<NodeId3D, SceneError> = addMeshNode(scene, parent, local, mesh, material);
	if (!added.ok) { return Result.err(MorphNodeError.Scene); }
	const node: NodeId3D = added.value;
	drawWithSkin(scene, node, geometry, palette, range);
	drawWithMorph(scene, node, morph, primitive);
	return Result.ok(node);
}
