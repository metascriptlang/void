// Where a morph node's vertices move: in the vertex stage, from the weights, offsets and descriptor
// in storage, or on the CPU, into a mesh of the node's own. As in the reference the GPU does it
// where it can (bevy_pbr render/morph.rs), and the mesh is then shared by every node that draws it.

import { stop } from "../stop";
import { MorphInstance, MeshTargets } from "../draw/meshTargets";
import { targetsOf } from "../draw/meshHolders";
import { DrawContext } from "../draw/context";
import { MeshId, hasMesh } from "../draw/handles";
import { pinMesh, releaseMesh, unpinMesh } from "../draw/meshHolders";
import { addDynamicMeshData } from "../draw/meshes";
import { storesMorphs } from "../gpu3d";
import { vec3 } from "../../math/math3d";
import { Bounds3D } from "../bounds";
import { isIndexed } from "../meshData";
import { morphedCover } from "../morphCover";
import { MorphGeometryError, deform, publishMorphGeometry, setWeights } from "../morphGeometry";
import { giveRun, takeRun } from "../storedRows";
import { storeDescriptor, writeWeights } from "../morphStore";
import { coverMorph } from "../skinGeometry";
import { Scene3D } from "./state";
import { SceneMorph } from "./tables";

// The targets node row `row` draws from storage with, null when the CPU has to deform its mesh: an
// app family has no program that reads them, an instanced or coloured node's rows hold a colour
// where the descriptor goes, and a range without indices starts at a vertex the stage cannot count
// from.
function storedTargets(scene: Scene3D, row: int32): MeshTargets | null {
	const instance = scene.meshes[row];
	const morph = instance.morph;
	const context: DrawContext = scene.context;
	if (morph === null || !storesMorphs() || instance.instances !== null ||
		instance.color !== null ||
		context.materials[instance.material.index].appFamily != 0 ||
		(instance.range !== null && !context.meshData[instance.morphBase.index].isIndexed())) {
		return null;
	}
	return targetsOf(
		context, instance.morphBase.index, morph.geometry.data, instance.morphPrimitive);
}

// Puts a morph node on the path its material, range, instances and colour allow, once one changed.
export function placeMorph(scene: Scene3D, row: int32): void {
	const morph = scene.meshes[row].morph;
	if (morph === null) { return; }
	const targets = storedTargets(scene, row);
	if (targets !== null) {
		if (scene.meshes[row].morphed === null) { storeNode(scene, row, morph, targets); }
	} else if (!scene.meshes[row].ownMesh) {
		leaveStorage(scene, row, morph);
		deformNode(scene, row, morph);
	}
}

function storeNode(scene: Scene3D, row: int32, morph: SceneMorph, targets: MeshTargets): void {
	const context: DrawContext = scene.context;
	dropOwnMesh(scene, row, morph);
	const count: int32 = morph.geometry.data.targetCount;
	if (morph.storedNodes == 0) {
		morph.firstWeight = context.morphs.weights.takeRun(count);
		writeWeights(context.morphs, morph.firstWeight, morph.geometry.weights);
		morph.storedRevision = morph.geometry.revision;
	}
	morph.storedNodes += 1;
	const descriptor: int32 = storeDescriptor(context.morphs, {
		firstWeight: morph.firstWeight, firstOffset: targets.stored.first,
		vertexCount: targets.stored.count / count, targetCount: count,
	});
	const stored: MorphInstance = {
		descriptor, slab: targets.stored.slab, bounds: Bounds3D.empty(),
	};
	scene.meshes[row].morphed = stored;
	scene.meshes[row].morphRevision = 0;
}

function leaveStorage(scene: Scene3D, row: int32, morph: SceneMorph): void {
	const context: DrawContext = scene.context;
	const stored = scene.meshes[row].morphed;
	if (stored === null) { return; }
	context.morphs.descriptors.giveRun(stored.descriptor, 1);
	scene.meshes[row].morphed = null;
	morph.storedNodes -= 1;
	if (morph.storedNodes == 0) {
		context.morphs.weights.giveRun(morph.firstWeight, morph.geometry.data.targetCount);
	}
}

function deformNode(scene: Scene3D, row: int32, morph: SceneMorph): void {
	const context: DrawContext = scene.context;
	if (!deform(morph.geometry).ok) { stopOnRefusedMesh(row); }
	const own = addDynamicMeshData(context, morph.geometry.meshes[scene.meshes[row].morphPrimitive]);
	if (!own.ok || !pinMesh(context, own.value).ok) { stopOnRefusedMesh(row); }
	scene.meshes[row].mesh = own.value;
	scene.meshes[row].ownMesh = true;
	scene.meshes[row].morphRevision = 0;
	morph.deformedNodes += 1;
}

// The node's own mesh goes, and its base takes its place.
function dropOwnMesh(scene: Scene3D, row: int32, morph: SceneMorph): void {
	if (!scene.meshes[row].ownMesh) { return; }
	const context: DrawContext = scene.context;
	const own: MeshId = scene.meshes[row].mesh;
	if (context.hasMesh(own) && (!unpinMesh(context, own).ok || !releaseMesh(context, own).ok)) {
		unreachable;
	}
	scene.meshes[row].mesh = scene.meshes[row].morphBase;
	scene.meshes[row].ownMesh = false;
	morph.deformedNodes -= 1;
}

// A morph node going away gives back what its path took; its mesh is then the pinned base.
export function releaseMorph(scene: Scene3D, row: int32): void {
	const morph = scene.meshes[row].morph;
	if (morph === null) { return; }
	leaveStorage(scene, row, morph);
	dropOwnMesh(scene, row, morph);
}

// The errors of the deformation itself come with the call that sets the weights only while a node
// needs the deformed vertices.
export function takeWeights(
	morph: SceneMorph, weights: Readonly<Span<float32>>,
): Result<int32, MorphGeometryError> {
	if (morph.deformedNodes > 0 || !storesMorphs()) {
		return publishMorphGeometry(morph.geometry, weights);
	}
	return setWeights(morph.geometry, weights);
}

// Brings the weights and the box of a node drawn from storage up to the morph's revision.
export function syncStoredMorph(scene: Scene3D, row: int32, morph: SceneMorph): void {
	const context: DrawContext = scene.context;
	const stored = scene.meshes[row].morphed;
	const targets = context.meshTargets[scene.meshes[row].morphBase.index];
	if (stored === null || targets === null) { unreachable; }
	if (morph.storedRevision != morph.geometry.revision) {
		writeWeights(context.morphs, morph.firstWeight, morph.geometry.weights);
		morph.storedRevision = morph.geometry.revision;
	}
	const base: Bounds3D = context.meshData[scene.meshes[row].morphBase.index].bounds;
	stored.bounds = morphedCover(base, targets.boxes, morph.geometry.weights);
	const skin = scene.meshes[row].skinGeometry;
	if (skin !== null) {
		const still: Bounds3D = { min: vec3(0.0, 0.0, 0.0), max: vec3(0.0, 0.0, 0.0) };
		skin.coverMorph(morphedCover(still, targets.boxes, morph.geometry.weights));
	}
}

function stopOnRefusedMesh(row: int32): never {
	stop(`the mesh of morph node row ${row} could not be deformed or uploaded`);
}
