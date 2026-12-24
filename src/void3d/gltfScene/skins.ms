import { GltfData, GltfSkinMesh } from "../gltf";
import { MorphData, rebased } from "../morphGeometry";
import { DrawRange, MaterialId, MeshId } from "../draw";
import { SkinPose, bind as bindSkinPose } from "../skinPose";
import { SkinGeometry, SkinShape, bindShape, of } from "../skinGeometry";
import { SkinPalette } from "../skinPalette";
import { MeshData } from "../meshData";
import {
	Scene3D,
	NodeId3D,
	Transform3D,
	addSkinMeshNode,
	addSkinMorphMeshNode,
	SceneMorph,
	isLive,
	setReceiveShadows,
} from "../scene";
import { GltfSceneError } from "./error";
import { GltfMeshBinding, GltfNodeBinding } from "./bindings";
import { unlitMesh } from "./meshMaterials";

// The document's morph over the skinned layout of its primitives.
export function skinnedMorph(data: GltfData, morph: int32): Result<MorphData, GltfSceneError> {
	const first: int32 = data.morphs[morph].firstPrimitive;
	const count: int32 = data.morphs[morph].data.primitives.length as int32;
	let bases: Vec<MeshData> = [];
	for (let mesh = first; mesh < first + count; mesh++) {
		const source = data.skinMeshes[mesh];
		if (source === null) { return Result.err(GltfSceneError.InvalidData); }
		bases.push(source.mesh);
	}
	const skinned = data.morphs[morph].data.rebased(bases);
	return skinned.ok ? Result.ok(skinned.value) : Result.err(GltfSceneError.MorphRefused);
}

const AT_PARENT: Transform3D = {
	position: { x: 0.0, y: 0.0, z: 0.0 }, rotation: { x: 0.0, y: 0.0, z: 0.0, w: 1.0 },
	scale: { x: 1.0, y: 1.0, z: 1.0 },
};

// How many nodes it added, one a part of each skinned mesh, under the node that has the skin.
export function attachGltfSkins(
	scene: Scene3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
	mapped: GltfNodeBinding,
	morphs: Span<SceneMorph | null>,
): Result<int32, GltfSceneError> {
	let addedCount: int32 = 0;
	for (let node = 0; node < data.nodes.length; node++) {
		const skin = data.nodes[node].skin;
		if (skin === null || !isLive(scene, mapped.nodes[node])) { continue; }
		const pose: SkinPose = try poseOf(scene, data, mapped, node, skin);
		addedCount += try addParts(scene, data, bindings, mapped, node, pose, morphs[node]);
	}
	return Result.ok(addedCount);
}

function poseOf(
	scene: Scene3D, data: GltfData, mapped: GltfNodeBinding, node: int32, skin: int32,
): Result<SkinPose, GltfSceneError> {
	let palettes: Vec<SkinPalette> = [];
	for (const mesh of data.nodes[node].skinMeshes) {
		const source = data.skinMeshes[mesh];
		if (source === null) { return Result.err(GltfSceneError.InvalidData); }
		for (const part of source.partition.parts) { palettes.push(part.palette); }
	}
	const pose = SkinPose.bindSkinPose(scene, data.skins[skin].joints, mapped.nodes,
		data.skins[skin].inverseBindMatrices, palettes);
	return pose.ok ? Result.ok(pose.value) : Result.err(GltfSceneError.SceneRefused);
}

function addParts(
	scene: Scene3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
	mapped: GltfNodeBinding,
	node: int32,
	pose: SkinPose,
	morph: SceneMorph | null,
): Result<int32, GltfSceneError> {
	const morphed = data.nodes[node].morph;
	const first: int32 = morphed === null ? 0 : data.morphs[morphed].firstPrimitive;
	let palette: int32 = 0;
	for (const mesh of data.nodes[node].skinMeshes) {
		const source = data.skinMeshes[mesh];
		const skinMesh = bindings[mesh].skinMesh;
		const skinMaterial = bindings[mesh].skinMaterial;
		if (source === null || skinMesh === null || skinMaterial === null) {
			return Result.err(GltfSceneError.BadMeshBinding);
		}
		const geometry: SkinGeometry = try geometryOf(source, bindings[mesh].skinShape, pose);
		let base: int32 = 0;
		for (const part of source.partition.parts) {
			const count: int32 = part.triangles.length as int32 * 3;
			const added: NodeId3D = try addPart(scene, mapped.nodes[node], skinMesh, skinMaterial,
				geometry, palette, { base: base, count: count }, morph, mesh - first);
			if (unlitMesh(data, mesh)) { setReceiveShadows(scene, added, false); }
			palette++;
			base += count;
		}
	}
	return Result.ok(palette);
}

function geometryOf(
	source: GltfSkinMesh, shared: Readonly<SkinShape> | null, pose: SkinPose,
): Result<SkinGeometry, GltfSceneError> {
	let shape: Readonly<SkinShape> | null = shared;
	if (shape === null) {
		const built = SkinShape.of(source.mesh, source.influences);
		if (!built.ok) { return Result.err(GltfSceneError.SceneRefused); }
		shape = built.value;
	}
	const geometry = SkinGeometry.bindShape(shape, pose);
	return geometry.ok ? Result.ok(geometry.value) : Result.err(GltfSceneError.SceneRefused);
}

function addPart(
	scene: Scene3D,
	under: NodeId3D,
	mesh: MeshId,
	material: MaterialId,
	geometry: SkinGeometry,
	palette: int32,
	range: DrawRange,
	morph: SceneMorph | null,
	primitive: int32,
): Result<NodeId3D, GltfSceneError> {
	if (morph === null) {
		const plain = addSkinMeshNode(
			scene, under, AT_PARENT, mesh, material, geometry, palette, range);
		return plain.ok ? Result.ok(plain.value) : Result.err(GltfSceneError.SceneRefused);
	}
	const moved = addSkinMorphMeshNode(
		scene, under, AT_PARENT, mesh, material, geometry, palette, range, morph, primitive);
	return moved.ok ? Result.ok(moved.value) : Result.err(GltfSceneError.SceneRefused);
}
