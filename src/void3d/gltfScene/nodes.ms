import { GltfData, validateGltfGraph } from "../gltf";
import {
	DrawContext,
	MeshId,
	MaterialId,
	requireOpen,
	hasMesh,
	hasMaterial,
	issuedMesh,
	issuedMaterial,
} from "../draw";
import { GltfLevelPlaces, addLevelNode, levelPlaces } from "../gltfLevelNode";
import { addGltfLight } from "../gltfLightNode";
import {
	Scene3D,
	NodeId3D,
	SceneError,
	Transform3D,
	addGroup,
	addMeshNode,
	addMorphMeshNode,
	MorphNodeError,
	isLive,
	remove,
	setName,
	setReceiveShadows,
	setVisible,
	NO_NODE_ID,
	liveRow,
} from "../scene";
import { GltfSceneError } from "./error";
import { GltfMeshBinding, GltfNodeBinding } from "./bindings";
import { unlitMesh } from "./meshMaterials";
import { NodeMorphs, bindNodeMorphs } from "./nodeMorphs";
import { attachGltfSkins } from "./skins";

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

export function addGltfBoundNodes(
	scene: Scene3D,
	parent: NodeId3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
): Result<GltfNodeBinding, GltfSceneError> {
	const _under: int32 = scene.liveRow(parent, "addGltfNodes");
	scene.context.requireOpen("addGltfNodes");
	try checkBindings(scene.context, data, bindings);
	if (!validateGltfGraph(data).ok) { return Result.err(GltfSceneError.InvalidData); }
	let morphs: NodeMorphs = try bindNodeMorphs(data, bindings);
	let mapped: GltfNodeBinding = { nodes: [], count: 0, morphs: [], lights: [] };
	for (let index = 0; index < data.nodes.length; index++) { mapped.nodes.push(NO_NODE_ID); }
	const added: Result<void, GltfSceneError> =
		addTree(scene, parent, data, bindings, morphs, mapped);
	if (!added.ok) {
		removeRoots(scene, data, mapped);
		return Result.err(added.error);
	}
	mapped.morphs = move morphs.states;
	return Result.ok(move mapped);
}

function checkBindings(
	context: DrawContext, data: GltfData, bindings: Readonly<Span<GltfMeshBinding>>,
): Result<void, GltfSceneError> {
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
	return Result.ok(null);
}

function removeRoots(scene: Scene3D, data: GltfData, mapped: GltfNodeBinding): void {
	for (const root of data.sceneRoots) {
		if (root >= 0 && root < mapped.nodes.length && isLive(scene, mapped.nodes[root])) {
			remove(scene, mapped.nodes[root]);
		}
	}
}

// A parent before its children, both in the document's order; then the skins, whose joints are
// nodes of the tree.
function addTree(
	scene: Scene3D,
	parent: NodeId3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
	morphs: NodeMorphs,
	ref mapped: GltfNodeBinding,
): Result<void, GltfSceneError> {
	let nodes: Vec<int32> = [];
	let parents: Vec<NodeId3D> = [];
	for (let i = (data.sceneRoots.length as int32) - 1; i >= 0; i--) {
		nodes.push(data.sceneRoots[i]);
		parents.push(parent);
	}
	const places: GltfLevelPlaces = levelPlaces(data);
	while ((nodes.length as int32) > 0) {
		const last: int32 = (nodes.length as int32) - 1;
		const index: int32 = nodes[last];
		const under: NodeId3D = parents[last];
		nodes.pop();
		parents.pop();
		const id: NodeId3D = try addNode(scene, under, data, bindings, morphs, places, index);
		const mesh: int32 = data.nodes[index].mesh;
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
	const attached: int32 = try attachGltfSkins(scene, data, bindings, mapped, morphs.states);
	mapped.count += attached;
	return Result.ok(null);
}

function addNode(
	scene: Scene3D,
	under: NodeId3D,
	data: GltfData,
	bindings: Readonly<Span<GltfMeshBinding>>,
	morphs: NodeMorphs,
	places: Readonly<GltfLevelPlaces>,
	index: int32,
): Result<NodeId3D, GltfSceneError> {
	const local: Transform3D = transformOf(data, index);
	const at: int32 = data.nodes[index].mesh;
	if (at < 0) { return Result.ok(addGroup(scene, under, local)); }
	const mesh: MeshId = bindings[at].mesh;
	const material: MaterialId = bindings[at].material;
	if (morphs.owners[index] >= 0) {
		const morph = morphs.states[morphs.owners[index]];
		if (morph === null) { return Result.err(GltfSceneError.MeshRefused); }
		const moved: Result<NodeId3D, MorphNodeError> = addMorphMeshNode(
			scene, under, local, mesh, material, morph, morphs.primitives[index]);
		return moved.ok ? Result.ok(moved.value) : Result.err(GltfSceneError.SceneRefused);
	}
	const added: Result<NodeId3D, SceneError> = places.finest[index] >= 0
		? addLevelNode(scene, under, local, mesh, material, data, places, index)
		: addMeshNode(scene, under, local, mesh, material);
	return added.ok ? Result.ok(added.value) : Result.err(GltfSceneError.SceneRefused);
}
