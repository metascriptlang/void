import { SkinGeometry } from "../skinGeometry";
import {
	MorphData,
	MorphGeometry,
	MorphGeometryError,
	bind as bindMorphGeometry,
} from "../morphGeometry";
import { MeshData } from "../meshData";
import { DrawContext } from "../draw/context";
import { MeshId, MaterialId } from "../draw/handles";
import { DrawRange } from "../draw/item";
import { SceneError, Scene3D, requireOpen } from "./state";
import { Transform3D, NodeId3D } from "./node";
import { SceneMorph } from "./tables";
import { laidOutAlike, sameIndices } from "./meshMatch";
import { validateSkinMesh } from "./skinCheck";
import { addMeshNode, drawWithSkin } from "./meshNodes";
import { placeMorph, takeWeights } from "./morphPath";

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
	const morph: SceneMorph = {
		geometry: move geometry, storedNodes: 0, deformedNodes: 0, firstWeight: 0, storedRevision: 0,
	};
	const _published: int32 = try takeWeights(morph, weights);
	return Result.ok(morph);
}

// Publishes a new revision; the scene takes it at its next refresh, collect or pick.
export function setMorphWeights(
	morph: SceneMorph, weights: Readonly<Span<float32>>,
): Result<int32, MorphGeometryError> {
	return takeWeights(morph, weights);
}

function validateMorphMesh(
	scene: Scene3D, mesh: MeshId, material: MaterialId, morph: SceneMorph, primitive: int32,
	skinned: boolean,
): Result<int32, MorphNodeError> {
	const context: DrawContext = scene.context;
	if (!context.hasMesh(mesh)) {
		return Result.err(context.issuedMesh(mesh)
			? MorphNodeError.StaleMesh : MorphNodeError.ForeignMesh);
	}
	if (!context.hasMaterial(material)) {
		return Result.err(context.issuedMaterial(material)
			? MorphNodeError.StaleMaterial : MorphNodeError.ForeignMaterial);
	}
	if (primitive < 0 || primitive >= (morph.geometry.data.primitives.length as int32)) {
		return Result.err(MorphNodeError.Primitive);
	}
	if (!morph.geometry.ready) { return Result.err(MorphNodeError.Unpublished); }
	const index: int32 = mesh.index;
	const base: Readonly<MeshData> = morph.geometry.data.primitives[primitive].base;
	if (context.meshData[index].hasSkin != skinned || base.hasSkin != skinned) {
		return Result.err(MorphNodeError.Skin);
	}
	if (!laidOutAlike(context.meshData[index], base) ||
		!sameIndices(context.meshData[index], base)) {
		return Result.err(MorphNodeError.Mesh);
	}
	return Result.ok(index);
}

// `mesh` holds the primitive's base, which every node of the same morph data can share; the node
// pins it as a mesh node does.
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
	placeMorph(scene, row);
}

// A morph node whose mesh has the skin layout: the weights move the primitive, the palette then
// poses it, and the skin geometry that bounds, culls and picks the node follows both (glTF 2.0
// section 3.7.3.3: morph targets, then skin).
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
	if (morph.geometry.data.primitives[primitive].base.vertices.length !=
		geometry.resting.source.vertices.length) {
		return Result.err(MorphNodeError.SkinMesh);
	}
	const added: Result<NodeId3D, SceneError> = addMeshNode(scene, parent, local, mesh, material);
	if (!added.ok) { return Result.err(MorphNodeError.Scene); }
	const node: NodeId3D = added.value;
	drawWithSkin(scene, node, geometry, palette, range);
	drawWithMorph(scene, node, morph, primitive);
	return Result.ok(node);
}
