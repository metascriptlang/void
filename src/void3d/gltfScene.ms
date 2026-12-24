import { GltfData, validateGltfGraph } from "./gltf";
import { GltfWeightTrack, sampleWeights } from "./gltfCurve";
import { MorphData } from "./morphGeometry";
import { DrawContext, requireOpen, hasMesh, hasMaterial, issuedMesh, issuedMaterial } from "./draw";
import { GltfLevelPlaces, addLevelNode, levelPlaces } from "./gltfLevelNode";
import { addGltfLight } from "./gltfLightNode";
import {
	Scene3D,
	NodeId3D,
	SceneError,
	Transform3D,
	addGroup,
	addMeshNode,
	addMorphMeshNode,
	MorphNodeError,
	bindSceneMorph,
	setMorphWeights,
	SceneMorph,
	isLive,
	remove,
	setMaterialOf,
	setMeshOf,
	setName,
	setReceiveShadows,
	setVisible,
	NO_NODE_ID,
	liveRow,
} from "./scene";
import { GltfSceneError } from "./gltfScene/error";
import { GltfMeshBinding, GltfNodeBinding } from "./gltfScene/bindings";
import { unlitMesh } from "./gltfScene/meshMaterials";
import { skinnedMorph, attachGltfSkins } from "./gltfScene/skins";

export { GltfSceneError } from "./gltfScene/error";
export { GltfMeshBinding, GltfLightNode, GltfNodeBinding } from "./gltfScene/bindings";
export { GltfPhysicalBlock, GltfAssets, isClosed, closeGltfAssets } from "./gltfScene/assets";
export { gltfProgramOf } from "./gltfScene/programs";
export { GltfMaterialSetup, gltfBlockOf } from "./gltfScene/blocks";
export { PhysicalDrawing, drawPhysicalWith, physicalDrawingOf } from "./gltfScene/physical";
export { GltfTextureRoles, gltfTextureRoles } from "./gltfScene/materials";
export { addGltfAssets } from "./gltfScene/upload";

function transformOf(data: GltfData, index: int32): Transform3D {
	return {
		position: data.nodes[index].local.position,
		rotation: data.nodes[index].local.rotation,
		scale: data.nodes[index].local.scale,
	};
}

export function addGltfNodes(
	scene: Scene3D,
	parent: NodeId3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
): Result<int32, GltfSceneError> {
	const added = try addGltfBoundNodes(scene, parent, data, bindings);
	return Result.ok(added.count);
}

function failedGltfNodes(
	scene: Scene3D,
	data: GltfData,
	mapped: GltfNodeBinding,
	error: GltfSceneError,
): Result<GltfNodeBinding, GltfSceneError> {
	for (const root of data.sceneRoots) {
		if (root >= 0 && root < mapped.nodes.length && isLive(scene, mapped.nodes[root])) {
			remove(scene, mapped.nodes[root]);
		}
	}
	return Result.err(error);
}

export function addGltfBoundNodes(
	scene: Scene3D,
	parent: NodeId3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
): Result<GltfNodeBinding, GltfSceneError> {
	const _under: int32 = scene.liveRow(parent, "addGltfNodes");
	const context: DrawContext = scene.context;
	context.requireOpen("addGltfNodes");
	if ((bindings.length as int32) != (data.meshes.length as int32)) {
		return Result.err(GltfSceneError.BadMeshBinding);
	}
	for (const binding of bindings) {
		const skinMesh = binding.skinMesh;
		const skinMaterial = binding.skinMaterial;
		if ((skinMesh === null) != (skinMaterial === null)) {
			return Result.err(GltfSceneError.BadMeshBinding);
		}
		if (skinMesh !== null && skinMaterial !== null
			&& (!context.hasMesh(skinMesh) || !context.hasMaterial(skinMaterial))) {
			return Result.err(GltfSceneError.BadMeshBinding);
		}
		if (!context.hasMesh(binding.mesh) || !context.hasMaterial(binding.material)) {
			const issued: boolean =
				context.issuedMesh(binding.mesh) && context.issuedMaterial(binding.material);
			return Result.err(
				issued ? GltfSceneError.BadMeshBinding : GltfSceneError.ForeignMeshBinding,
			);
		}
	}
	const valid = validateGltfGraph(data);
	if (!valid.ok) { return Result.err(GltfSceneError.InvalidData); }
	let owners: Vec<int32> = [];
	let primitives: Vec<int32> = [];
	let morphs: Vec<SceneMorph | null> = [];
	for (let index = 0; index < data.nodes.length; index++) {
		owners.push(-1);
		primitives.push(0);
		morphs.push(null);
	}
	for (let index = 0; index < data.nodes.length; index++) {
		const morph = data.nodes[index].morph;
		if (morph === null) { continue; }
		const first: int32 = data.morphs[morph].firstPrimitive;
		const count: int32 = data.morphs[morph].data.primitives.length as int32;
		if (first < 0 || count < 1 || first > (data.meshes.length as int32) - count) {
			return Result.err(GltfSceneError.InvalidData);
		}
		let morphData: Readonly<MorphData> = data.morphs[morph].data;
		if (data.nodes[index].skin !== null) {
			const skinMeshes = data.nodes[index].skinMeshes;
			if ((skinMeshes.length as int32) != count) {
				return Result.err(GltfSceneError.InvalidData);
			}
			for (let primitive = 0; primitive < count; primitive++) {
				if (skinMeshes[primitive] != first + primitive) {
					return Result.err(GltfSceneError.InvalidData);
				}
			}
			morphData = bindings[first].skinMorph ?? try skinnedMorph(data, morph);
		}
		const bound = bindSceneMorph(morphData, data.nodes[index].weights);
		if (!bound.ok) { return Result.err(GltfSceneError.MorphRefused); }
		morphs[index] = bound.value;
		if (data.nodes[index].skin !== null) { continue; }
		const own: int32 = data.nodes[index].mesh;
		if (own >= 0) {
			if (own < first || own >= first + count) {
				return Result.err(GltfSceneError.InvalidData);
			}
			owners[index] = index;
			primitives[index] = own - first;
			continue;
		}
		for (const child of data.nodes[index].children) {
			const mesh: int32 = data.nodes[child].mesh;
			if (data.nodes[child].morph === null && mesh >= first && mesh < first + count) {
				owners[child] = index;
				primitives[child] = mesh - first;
			}
		}
	}
	let nodes: Vec<int32> = [];
	let parents: Vec<NodeId3D> = [];
	for (let i = (data.sceneRoots.length as int32) - 1; i >= 0; i--) {
		nodes.push(data.sceneRoots[i]);
		parents.push(parent);
	}
	const places: GltfLevelPlaces = levelPlaces(data);
	let mapped: GltfNodeBinding = { nodes: [], count: 0, morphs: [], lights: [] };
	for (let index = 0; index < data.nodes.length; index++) { mapped.nodes.push(NO_NODE_ID); }
	while ((nodes.length as int32) > 0) {
		const last: int32 = (nodes.length as int32) - 1;
		const index: int32 = nodes[last];
		const under: NodeId3D = parents[last];
		nodes.pop();
		parents.pop();
		let id: NodeId3D = NO_NODE_ID;
		const mesh: int32 = data.nodes[index].mesh;
		if (mesh < 0) {
			id = addGroup(scene, under, transformOf(data, index));
		} else if (owners[index] >= 0) {
			const owner = morphs[owners[index]];
			if (owner === null) {
				return failedGltfNodes(scene, data, mapped, GltfSceneError.MeshRefused);
			}
			const added: Result<NodeId3D, MorphNodeError> = addMorphMeshNode(
				scene, under, transformOf(data, index),
				bindings[mesh].mesh, bindings[mesh].material, owner, primitives[index],
			);
			if (!added.ok) {
				return failedGltfNodes(scene, data, mapped, GltfSceneError.SceneRefused);
			}
			id = added.value;
		} else {
			const added: Result<NodeId3D, SceneError> = places.finest[index] >= 0
				? addLevelNode(scene, under, transformOf(data, index), bindings[mesh].mesh,
					bindings[mesh].material, data, places, index)
				: addMeshNode(scene, under, transformOf(data, index), bindings[mesh].mesh,
					bindings[mesh].material);
			if (!added.ok) {
				return failedGltfNodes(scene, data, mapped, GltfSceneError.SceneRefused);
			}
			id = added.value;
		}
		if (mesh >= 0 && unlitMesh(data, mesh)) { setReceiveShadows(scene, id, false); }
		setName(scene, id, data.nodes[index].name);
		mapped.nodes[index] = id;
		mapped.count++;
		if (data.nodes[index].hidden) { setVisible(scene, id, false); }
		const light = data.nodes[index].light;
		if (light !== null) {
			mapped.lights.push({ light: light.index, node: addGltfLight(scene, id, light) });
			mapped.count++;
		}
		const childCount: int32 = data.nodes[index].children.length as int32;
		for (let i = childCount - 1; i >= 0; i--) {
			nodes.push(data.nodes[index].children[i]);
			parents.push(id);
		}
	}
	const attached = attachGltfSkins(scene, data, bindings, mapped, morphs);
	if (!attached.ok) { return failedGltfNodes(scene, data, mapped, attached.error); }
	mapped.count += attached.value;
	mapped.morphs = move morphs;
	return Result.ok(move mapped);
}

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
