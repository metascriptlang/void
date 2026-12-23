import { GltfError } from "../gltfJson";
import { vertexCount } from "../meshData";
import { NO_MESH, GltfData } from "./data";

// What a walk from the scene's roots found of each node; `parents` and `roots` stay empty without
// skins, which alone ask for them.
struct GraphWalk {
	reached: Vec<boolean>;
	parents: Vec<int32>;
	roots: Vec<int32>;
	count: int32;
}

// The number of nodes the scene reaches.
export function validateGltfGraph(data: GltfData): Result<int32, GltfError> {
	const walk: GraphWalk = try walkGraph(data);
	for (let node = 0; node < data.nodes.length; node++) {
		const skin = data.nodes[node].skin;
		if (!walk.reached[node] || skin === null) { continue; }
		if (skin < 0 || skin >= data.skins.length || data.nodes[node].skinMeshes.length < 1 ||
			!jointsShareRoot(data, skin, walk) || !influencesFit(data, node, skin)) {
			return Result.err(GltfError.BadNode);
		}
	}
	return Result.ok(walk.count);
}

function walkGraph(data: GltfData): Result<GraphWalk, GltfError> {
	const nodeCount: int32 = data.nodes.length as int32;
	const skinned: boolean = data.skins.length > 0;
	let reached: Vec<boolean> = new Array(nodeCount);
	let walk: GraphWalk = { reached: move reached, parents: [], roots: [], count: 0 };
	if (skinned) {
		for (let i = 0; i < nodeCount; i++) { walk.parents.push(-1); walk.roots.push(-1); }
	}
	let stack: Vec<int32> = [];
	for (let i = (data.sceneRoots.length as int32) - 1; i >= 0; i--) {
		const root: int32 = data.sceneRoots[i];
		if (root < 0 || root >= nodeCount) { return Result.err(GltfError.BadNode); }
		if (skinned) { walk.roots[root] = root; }
		stack.push(root);
	}
	while (stack.length > 0) {
		const node: int32 = stack.pop() ?? -1;
		const mesh: int32 = data.nodes[node].mesh;
		if (walk.reached[node] || mesh < NO_MESH || mesh >= data.meshes.length) {
			return Result.err(GltfError.BadNode);
		}
		walk.reached[node] = true;
		walk.count += 1;
		for (let i = (data.nodes[node].children.length as int32) - 1; i >= 0; i--) {
			const child: int32 = data.nodes[node].children[i];
			if (child < 0 || child >= nodeCount) { return Result.err(GltfError.BadNode); }
			if (skinned) {
				walk.parents[child] = node;
				walk.roots[child] = walk.roots[node];
			}
			stack.push(child);
		}
	}
	return Result.ok(move walk);
}

// Whether every joint of the skin is reached, under one root and, when it has one, its skeleton.
function jointsShareRoot(data: GltfData, index: int32, walk: GraphWalk): boolean {
	const jointCount = data.skins[index].joints.length;
	if (jointCount < 1 || data.skins[index].inverseBindMatrices.length != jointCount) {
		return false;
	}
	const skeleton = data.skins[index].skeleton;
	let root: int32 = -1;
	for (const joint of data.skins[index].joints) {
		if (joint < 0 || joint >= walk.reached.length || !walk.reached[joint]) { return false; }
		if (root < 0) { root = walk.roots[joint]; }
		if (walk.roots[joint] != root) { return false; }
		if (skeleton === null) { continue; }
		let ancestor: int32 = joint;
		while (ancestor >= 0 && ancestor != skeleton) { ancestor = walk.parents[ancestor]; }
		if (ancestor < 0) { return false; }
	}
	return true;
}

// Whether the node's meshes carry four influences a vertex, each of a joint its skin has.
function influencesFit(data: GltfData, node: int32, skin: int32): boolean {
	const jointCount = data.skins[skin].joints.length;
	for (const mesh of data.nodes[node].skinMeshes) {
		if (mesh < 0 || mesh >= data.skinMeshes.length) { return false; }
		const input = data.skinMeshes[mesh];
		if (input === null || input.influences.joints.length != input.mesh.vertexCount() * 4 ||
			input.influences.weights.length != input.influences.joints.length) {
			return false;
		}
		for (const joint of input.influences.joints) {
			if (joint < 0 || joint >= jointCount) { return false; }
		}
	}
	return true;
}
