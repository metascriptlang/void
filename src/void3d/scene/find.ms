import { MaterialId } from "../draw";
import { NO_NODE_3D, NodeKind, NodeId3D } from "./node";
import { SceneError, Scene3D, isLive, nodeIdAt, liveRow } from "./state";
import { connectedRow } from "./tree";

export function setName(scene: Scene3D, id: NodeId3D, name: string): void {
	const row: int32 = scene.liveRow(id, "setName");
	scene.nodes[row].name = name;
}

export function nameOf(this scene: Scene3D, id: NodeId3D): Result<string, SceneError> {
	if (!scene.isLive(id)) { return Result.err(SceneError.StaleNode); }
	return Result.ok(scene.nodes[id.index].name);
}

// h3d.scene.Object.getObjectByName: self first, then children in order, depth-first. A miss is
// an error rather than a null id, so a caller cannot quietly address the root by accident.
export function findByName(
	this scene: Scene3D,
	from: NodeId3D,
	name: string,
): Result<NodeId3D, SceneError> {
	if (!scene.isLive(from)) { return Result.err(SceneError.StaleNode); }
	let stack: Vec<int32> = [from.index];
	while ((stack.length as int32) > 0) {
		const last: int32 = (stack.length as int32) - 1;
		const index: int32 = stack[last];
		stack.pop();
		if (scene.nodes[index].name == name) {
			return Result.ok(scene.nodeIdAt(index));
		}
		const count: int32 = scene.nodes[index].children.length as int32;
		for (let i = count - 1; i >= 0; i--) {
			stack.push(scene.nodes[index].children[i]);
		}
	}
	return Result.err(SceneError.NodeNotFound);
}

export function getMeshes(
	this scene: Scene3D,
	from: NodeId3D,
): Result<Vec<NodeId3D>, SceneError> {
	if (!scene.isLive(from)) { return Result.err(SceneError.StaleNode); }
	let found: Vec<NodeId3D> = [];
	let stack: Vec<int32> = [from.index];
	while ((stack.length as int32) > 0) {
		const last: int32 = (stack.length as int32) - 1;
		const index: int32 = stack[last];
		stack.pop();
		if (scene.nodes[index].kind == NodeKind.Mesh) {
			found.push(scene.nodeIdAt(index));
		}
		const count: int32 = scene.nodes[index].children.length as int32;
		for (let i = count - 1; i >= 0; i--) {
			stack.push(scene.nodes[index].children[i]);
		}
	}
	return Result.ok(found);
}

export function getMaterials(
	this scene: Scene3D,
	from: NodeId3D,
	recursive: boolean = true,
): Result<Vec<MaterialId>, SceneError> {
	if (!scene.isLive(from)) { return Result.err(SceneError.StaleNode); }
	let found: Vec<MaterialId> = [];
	if (!recursive) {
		if (scene.nodes[from.index].kind == NodeKind.Mesh) {
			found.push(scene.meshes[scene.nodes[from.index].payload].material);
		}
		return Result.ok(found);
	}
	const nodes: Vec<NodeId3D> = try scene.getMeshes(from);
	for (const node of nodes) {
		const material: MaterialId = scene.meshes[scene.nodes[node.index].payload].material;
		let present: boolean = false;
		for (const earlier of found) {
			if (earlier.store == material.store && earlier.index == material.index
				&& earlier.generation == material.generation) {
				present = true;
				break;
			}
		}
		if (!present) { found.push(material); }
	}
	return Result.ok(found);
}

export function containsNode(
	this scene: Scene3D,
	ancestor: NodeId3D,
	node: NodeId3D,
): Result<boolean, SceneError> {
	if (!scene.isLive(ancestor) || !scene.isLive(node)) {
		return Result.err(SceneError.StaleNode);
	}
	let at: int32 = scene.parents[node.index];
	while (at != NO_NODE_3D) {
		if (at == ancestor.index) { return Result.ok(true); }
		at = scene.parents[at];
	}
	return Result.ok(false);
}

export function isConnected(this scene: Scene3D, id: NodeId3D): boolean {
	return scene.isLive(id) && connectedRow(scene, id.index);
}
