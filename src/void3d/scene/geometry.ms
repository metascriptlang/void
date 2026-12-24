import { stop } from "../stop";
import { SkinGeometryError, syncBounds, boundsCurrent, setSourceVertices } from "../skinGeometry";
import { syncSkinPose, jointsMoved } from "../skinPose";
import {
	STEP_SKIN_MOVED,
	STEP_SKIN_POSE,
	STEP_SKIN_BOUNDS,
	stepClock,
	endStep,
} from "../frameSteps";
import { MorphGeometryError, deform } from "../morphGeometry";
import { syncStoredMorph } from "./morphPath";
import { setMeshVertices } from "../draw/meshes";
import { Scene3D, requireOpen } from "./state";
import { syncInstanceBounds } from "./instances";
import { syncWorld } from "./world";

export enum SceneSyncError {
	Skin,
	Morph,
}

export function syncSceneSkinGeometry(scene: Scene3D): Result<int32, SkinGeometryError> {
	scene.requireOpen("syncSceneSkinGeometry");
	if (scene.skinNodes < 0) { return Result.err(SkinGeometryError.Shape); }
	if (scene.skinNodes == 0) { return Result.ok(0); }
	const _synced: int32 = syncWorld(scene);
	let published: int32 = 0;
	for (let i = 0; i < scene.meshes.length; i++) {
		const geometry = scene.meshes[i].skinGeometry;
		if (geometry === null) { continue; }
		if (geometry.pose.scene.serial != scene.serial) {
			return Result.err(SkinGeometryError.Pose);
		}
		let moveStart: float64 = stepClock();
		const moved: boolean = geometry.pose.jointsMoved();
		moveStart = endStep(STEP_SKIN_MOVED, moveStart);
		if (moved && !geometry.pose.syncSkinPose().ok) {
			return Result.err(SkinGeometryError.Pose);
		}
		const boundsStart: float64 = endStep(STEP_SKIN_POSE, moveStart);
		if (geometry.boundsCurrent()) { continue; }
		const _joints: int32 = try geometry.syncBounds();
		const _bounded: float64 = endStep(STEP_SKIN_BOUNDS, boundsStart);
		published += 1;
	}
	return Result.ok(published);
}

// Morph first: a skinned morph node hands its morphed vertices to its skin geometry, which the
// skin deform then poses.
export function syncSceneGeometry(scene: Scene3D): Result<int32, SceneSyncError> {
	const morphs = syncSceneMorphGeometry(scene);
	if (!morphs.ok) { return Result.err(SceneSyncError.Morph); }
	const skins = syncSceneSkinGeometry(scene);
	if (!skins.ok) { return Result.err(SceneSyncError.Skin); }
	syncInstanceBounds(scene);
	return Result.ok(skins.value + morphs.value);
}

// Brings each morph node up to its morph's weights, once per new revision: the weights and the box
// of one the GPU morphs, and otherwise the deformed primitive mirrored into the node's mesh, so
// bounds, culling, picking, the shadow pass and the next upload all read the one deformation. A
// geometry whose last publish failed is an error, not the previous shape.
export function syncSceneMorphGeometry(scene: Scene3D): Result<int32, MorphGeometryError> {
	scene.requireOpen("syncSceneMorphGeometry");
	if (scene.morphNodes < 0) { return Result.err(MorphGeometryError.Shape); }
	if (scene.morphNodes == 0) { return Result.ok(0); }
	let mirrored: int32 = 0;
	for (let i = 0; i < (scene.meshes.length as int32); i++) {
		const morph = scene.meshes[i].morph;
		if (morph === null) { continue; }
		if (!morph.geometry.ready) { return Result.err(MorphGeometryError.Unpublished); }
		if (morph.geometry.revision == scene.meshes[i].morphRevision) { continue; }
		if (scene.meshes[i].morphed !== null) {
			syncStoredMorph(scene, i, morph);
			scene.meshes[i].morphRevision = morph.geometry.revision;
			mirrored += 1;
			continue;
		}
		const _deformed: int32 = try deform(morph.geometry);
		const primitive: int32 = scene.meshes[i].morphPrimitive;
		if (!setMeshVertices(
			scene.context, scene.meshes[i].mesh, morph.geometry.meshes[primitive],
		).ok) {
			return Result.err(MorphGeometryError.Shape);
		}
		const skin = scene.meshes[i].skinGeometry;
		if (skin !== null &&
			!skin.setSourceVertices(morph.geometry.meshes[primitive].vertices).ok) {
			return Result.err(MorphGeometryError.Shape);
		}
		scene.meshes[i].morphRevision = morph.geometry.revision;
		mirrored += 1;
	}
	return Result.ok(mirrored);
}

export function stopOnSyncError(call: string, error: SceneSyncError): void {
	stop(`${call} cannot publish ${error.toString()} geometry`);
}
