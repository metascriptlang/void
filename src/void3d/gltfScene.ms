import { GltfData } from "./gltf";
import { GltfWeightTrack, sampleWeights } from "./gltfCurve";
import {
	Scene3D,
	NodeId3D,
	setMorphWeights,
	SceneMorph,
	isLive,
	setMaterialOf,
	setMeshOf,
	setReceiveShadows,
} from "./scene";
import { GltfSceneError } from "./gltfScene/error";
import { GltfMeshBinding, GltfNodeBinding } from "./gltfScene/bindings";
import { unlitMesh } from "./gltfScene/meshMaterials";

export { GltfSceneError } from "./gltfScene/error";
export { GltfMeshBinding, GltfLightNode, GltfNodeBinding } from "./gltfScene/bindings";
export { GltfPhysicalBlock, GltfAssets, isClosed, closeGltfAssets } from "./gltfScene/assets";
export { gltfProgramOf } from "./gltfScene/programs";
export { GltfMaterialSetup, gltfBlockOf } from "./gltfScene/blocks";
export { PhysicalDrawing, drawPhysicalWith, physicalDrawingOf } from "./gltfScene/physical";
export { GltfTextureRoles, gltfTextureRoles } from "./gltfScene/materials";
export { addGltfAssets } from "./gltfScene/upload";
export { addGltfNodes, addGltfBoundNodes } from "./gltfScene/nodes";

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

export enum GltfMorphPoseError {
	Target,
	DuplicateTrack,
	Curve,
	Publish,
}

// Weights tracks of one clip over the nodes `addGltfBoundNodes` made, the morph twin of
// gltfPose.ms' GltfPose: a sample publishes each track's node once, however many primitives it has.
export interface GltfMorphPose {
	morphs: Vec<SceneMorph | null>;
	tracks: Vec<GltfWeightTrack>;
}

export function bindMorphPose(
	this typeof GltfMorphPose,
	morphs: Span<SceneMorph | null>,
	tracks: Readonly<Span<GltfWeightTrack>>,
): Result<GltfMorphPose, GltfMorphPoseError> {
	let pose: GltfMorphPose = { morphs: [], tracks: [] };
	for (const morph of morphs) { pose.morphs.push(morph); }
	for (let i = 0; i < tracks.length; i++) {
		const source: int32 = tracks[i].sourceNode;
		if (source < 0 || source >= (morphs.length as int32)) {
			return Result.err(GltfMorphPoseError.Target);
		}
		const morph = morphs[source];
		if (morph === null || morph.geometry.data.targetCount != tracks[i].curve.targetCount) {
			return Result.err(GltfMorphPoseError.Target);
		}
		for (let previous = 0; previous < i; previous++) {
			if (tracks[previous].sourceNode == source) {
				return Result.err(GltfMorphPoseError.DuplicateTrack);
			}
		}
		pose.tracks.push({ sourceNode: source, curve: tracks[i].curve });
	}
	return Result.ok(pose);
}

export function sampleMorphPose(
	this pose: GltfMorphPose, seconds: float64,
): Result<int32, GltfMorphPoseError> {
	for (let i = 0; i < pose.tracks.length; i++) {
		const morph = pose.morphs[pose.tracks[i].sourceNode];
		if (morph === null) { return Result.err(GltfMorphPoseError.Target); }
		const weights = pose.tracks[i].curve.sampleWeights(seconds);
		if (!weights.ok) { return Result.err(GltfMorphPoseError.Curve); }
		if (!setMorphWeights(morph, weights.value).ok) {
			return Result.err(GltfMorphPoseError.Publish);
		}
	}
	return Result.ok(pose.tracks.length as int32);
}
