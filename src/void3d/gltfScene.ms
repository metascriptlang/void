import { GltfWeightTrack, sampleWeights } from "./gltfCurve";
import { setMorphWeights, SceneMorph } from "./scene";

export { GltfSceneError } from "./gltfScene/error";
export { GltfMeshBinding, GltfLightNode, GltfNodeBinding } from "./gltfScene/bindings";
export { GltfPhysicalBlock, GltfAssets, isClosed, closeGltfAssets } from "./gltfScene/assets";
export { gltfProgramOf } from "./gltfScene/programs";
export { GltfMaterialSetup, gltfBlockOf } from "./gltfScene/blocks";
export { PhysicalDrawing, drawPhysicalWith, physicalDrawingOf } from "./gltfScene/physical";
export { GltfTextureRoles, gltfTextureRoles } from "./gltfScene/materials";
export { addGltfAssets } from "./gltfScene/upload";
export { addGltfNodes, addGltfBoundNodes } from "./gltfScene/nodes";
export { showGltfVariant } from "./gltfScene/variants";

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
