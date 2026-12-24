import { GltfData } from "../gltf";
import { MorphData } from "../morphGeometry";
import { bindSceneMorph, SceneMorph } from "../scene";
import { GltfSceneError } from "./error";
import { GltfMeshBinding } from "./bindings";
import { skinnedMorph } from "./skins";

// By node: the morph state of one whose mesh has targets; and for one that draws a primitive of
// such a mesh, the node with the state (-1 for none) and which primitive.
export struct NodeMorphs {
	states: Vec<SceneMorph | null>;
	owners: Vec<int32>;
	primitives: Vec<int32>;
}

export function bindNodeMorphs(
	data: GltfData, bindings: Readonly<Span<GltfMeshBinding>>,
): Result<NodeMorphs, GltfSceneError> {
	let morphs: NodeMorphs = { states: [], owners: [], primitives: [] };
	for (let index = 0; index < data.nodes.length; index++) {
		morphs.states.push(null);
		morphs.owners.push(-1);
		morphs.primitives.push(0);
	}
	for (let index = 0; index < data.nodes.length; index++) {
		const morph = data.nodes[index].morph;
		if (morph === null) { continue; }
		const first: int32 = data.morphs[morph].firstPrimitive;
		const count: int32 = data.morphs[morph].data.primitives.length as int32;
		if (first < 0 || count < 1 || first > (data.meshes.length as int32) - count) {
			return Result.err(GltfSceneError.InvalidData);
		}
		const skinned: boolean = data.nodes[index].skin !== null;
		let shape: Readonly<MorphData> = data.morphs[morph].data;
		if (skinned) {
			if (!drawsEveryPrimitive(data, index, first, count)) {
				return Result.err(GltfSceneError.InvalidData);
			}
			shape = bindings[first].skinMorph ?? try skinnedMorph(data, morph);
		}
		const bound = bindSceneMorph(shape, data.nodes[index].weights);
		if (!bound.ok) { return Result.err(GltfSceneError.MorphRefused); }
		morphs.states[index] = bound.value;
		if (!skinned) { try ownPrimitives(morphs, data, index, first, count); }
	}
	return Result.ok(move morphs);
}

function drawsEveryPrimitive(data: GltfData, node: int32, first: int32, count: int32): boolean {
	const meshes = data.nodes[node].skinMeshes;
	if ((meshes.length as int32) != count) { return false; }
	for (let primitive = 0; primitive < count; primitive++) {
		if (meshes[primitive] != first + primitive) { return false; }
	}
	return true;
}

// The primitives stand on the node itself, or on children of it that have no morph of their own.
function ownPrimitives(
	ref morphs: NodeMorphs, data: GltfData, index: int32, first: int32, count: int32,
): Result<void, GltfSceneError> {
	const own: int32 = data.nodes[index].mesh;
	if (own >= 0) {
		if (own < first || own >= first + count) { return Result.err(GltfSceneError.InvalidData); }
		morphs.owners[index] = index;
		morphs.primitives[index] = own - first;
		return Result.ok(null);
	}
	for (const child of data.nodes[index].children) {
		const mesh: int32 = data.nodes[child].mesh;
		if (data.nodes[child].morph === null && mesh >= first && mesh < first + count) {
			morphs.owners[child] = index;
			morphs.primitives[child] = mesh - first;
		}
	}
	return Result.ok(null);
}
