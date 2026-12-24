import { GltfData } from "../gltf";
import { MorphData, rebased } from "../morphGeometry";
import { DrawRange } from "../draw";
import { vec3, identityQuat } from "../../math/math3d";
import { SkinPose, bind as bindSkinPose } from "../skinPose";
import { SkinGeometry, SkinShape, bindShape, of } from "../skinGeometry";
import { SkinPalette } from "../skinPalette";
import { MeshData } from "../meshData";
import {
	Scene3D,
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

export function attachGltfSkins(
	scene: Scene3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
	mapped: GltfNodeBinding,
	morphs: Span<SceneMorph | null>,
): Result<int32, GltfSceneError> {
	let addedCount: int32 = 0;
	for (let node = 0; node < data.nodes.length; node++) {
		const skinIndex = data.nodes[node].skin;
		if (skinIndex === null || !isLive(scene, mapped.nodes[node])) { continue; }
		const sourceSkin = data.skins[skinIndex];
		let palettes: Vec<SkinPalette> = [];
		for (const mesh of data.nodes[node].skinMeshes) {
			const source = data.skinMeshes[mesh];
			if (source === null) { return Result.err(GltfSceneError.InvalidData); }
			for (const part of source.partition.parts) { palettes.push(part.palette); }
		}
		const pose = SkinPose.bindSkinPose(scene, sourceSkin.joints, mapped.nodes,
			sourceSkin.inverseBindMatrices, palettes);
		if (!pose.ok) { return Result.err(GltfSceneError.SceneRefused); }
		let palette: int32 = 0;
		for (const mesh of data.nodes[node].skinMeshes) {
			const source = data.skinMeshes[mesh];
			const skinMesh = bindings[mesh].skinMesh;
			const skinMaterial = bindings[mesh].skinMaterial;
			if (source === null || skinMesh === null || skinMaterial === null) {
				return Result.err(GltfSceneError.BadMeshBinding);
			}
			let shape = bindings[mesh].skinShape;
			if (shape === null) {
				const built = SkinShape.of(source.mesh, source.influences);
				if (!built.ok) { return Result.err(GltfSceneError.SceneRefused); }
				shape = built.value;
			}
			const geometry = SkinGeometry.bindShape(shape, pose.value);
			if (!geometry.ok) { return Result.err(GltfSceneError.SceneRefused); }
			let base: int32 = 0;
			for (const part of source.partition.parts) {
				const count: int32 = part.triangles.length as int32 * 3;
				const range: DrawRange = { base: base, count: count };
				const local: Transform3D = {
					position: vec3(0, 0, 0), rotation: identityQuat(), scale: vec3(1, 1, 1),
				};
				const morph = morphs[node];
				if (morph === null) {
					const added = addSkinMeshNode(scene, mapped.nodes[node], local,
						skinMesh, skinMaterial, geometry.value, palette, range);
					if (!added.ok) { return Result.err(GltfSceneError.SceneRefused); }
					if (unlitMesh(data, mesh)) { setReceiveShadows(scene, added.value, false); }
				} else {
					const morphed = data.nodes[node].morph;
					const added = addSkinMorphMeshNode(scene, mapped.nodes[node], local,
						skinMesh, skinMaterial, geometry.value, palette, range, morph,
						mesh - (morphed === null ? 0 : data.morphs[morphed].firstPrimitive));
					if (!added.ok) { return Result.err(GltfSceneError.SceneRefused); }
					if (unlitMesh(data, mesh)) { setReceiveShadows(scene, added.value, false); }
				}
				addedCount++;
				palette++;
				base += count;
			}
		}
	}
	return Result.ok(addedCount);
}
