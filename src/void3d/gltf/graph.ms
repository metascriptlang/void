import { GltfError } from "../gltfJson";
import { vertexCount } from "../meshData";
import { NO_MESH, GltfData } from "./data";

export function validateGltfGraph(data: GltfData): Result<int32, GltfError> {
	let states: Vec<int32> = new Array(data.nodes.length as int32);
	for (let i = 0; i < (states.length as int32); i++) { states[i] = 0; }
	const skinned: boolean = data.skins.length > 0;
	let parents: Vec<int32> = [];
	let roots: Vec<int32> = [];
	if (skinned) {
		for (let i = 0; i < data.nodes.length; i++) { parents.push(-1); roots.push(-1); }
	}
	let stack: Vec<int32> = [];
	for (let i = (data.sceneRoots.length as int32) - 1; i >= 0; i--) {
		const root: int32 = data.sceneRoots[i];
		if (root < 0 || root >= data.nodes.length) { return Result.err(GltfError.BadNode); }
		if (skinned) { roots[root] = root; }
		stack.push(root);
	}
	let count: int32 = 0;
	while ((stack.length as int32) > 0) {
		const last: int32 = (stack.length as int32) - 1;
		const index: int32 = stack[last];
		stack.pop();
		if (index < 0 || index >= (data.nodes.length as int32) || states[index] != 0) {
			return Result.err(GltfError.BadNode);
		}
		const mesh: int32 = data.nodes[index].mesh;
		if (mesh < NO_MESH || mesh >= (data.meshes.length as int32)) {
			return Result.err(GltfError.BadNode);
		}
		states[index] = 1;
		count += 1;
		const childCount: int32 = data.nodes[index].children.length as int32;
		for (let i = childCount - 1; i >= 0; i--) {
			const child: int32 = data.nodes[index].children[i];
			if (child < 0 || child >= data.nodes.length) { return Result.err(GltfError.BadNode); }
			if (skinned) {
				parents[child] = index;
				roots[child] = roots[index];
			}
			stack.push(child);
		}
	}
	for (let node = 0; node < data.nodes.length; node++) {
		const skinIndex = data.nodes[node].skin;
		if (states[node] == 0 || skinIndex === null) { continue; }
		if (skinIndex < 0 || skinIndex >= data.skins.length
			|| data.nodes[node].skinMeshes.length < 1) { return Result.err(GltfError.BadNode); }
		const skin = data.skins[skinIndex];
		if (skin.joints.length < 1 || skin.inverseBindMatrices.length != skin.joints.length) {
			return Result.err(GltfError.BadNode);
		}
		let commonRoot: int32 = -1;
		const skeleton = skin.skeleton;
		for (const joint of skin.joints) {
			if (joint < 0 || joint >= states.length || states[joint] == 0) {
				return Result.err(GltfError.BadNode);
			}
			if (commonRoot < 0) { commonRoot = roots[joint]; }
			if (roots[joint] != commonRoot) { return Result.err(GltfError.BadNode); }
			if (skeleton !== null) {
				let ancestor: int32 = joint;
				while (ancestor >= 0 && ancestor != skeleton) { ancestor = parents[ancestor]; }
				if (ancestor < 0) { return Result.err(GltfError.BadNode); }
			}
		}
		for (const mesh of data.nodes[node].skinMeshes) {
			if (mesh < 0 || mesh >= data.skinMeshes.length) {
				return Result.err(GltfError.BadNode);
			}
			const input = data.skinMeshes[mesh];
			if (input === null) { return Result.err(GltfError.BadNode); }
			if (input.influences.joints.length != input.mesh.vertexCount() * 4
				|| input.influences.weights.length != input.influences.joints.length) {
				return Result.err(GltfError.BadNode);
			}
			for (const joint of input.influences.joints) {
				if (joint < 0 || joint >= skin.joints.length) {
					return Result.err(GltfError.BadNode);
				}
			}
		}
	}
	return Result.ok(count);
}
