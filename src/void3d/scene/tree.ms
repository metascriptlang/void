import { identity } from "../../math/math3d";
import { claim } from "../slots";
import { DEFAULT_LAYERS } from "../layers";
import { NodeFlag, NO_NODE_3D, NodeKind, Transform3D, NodeId3D, Object3D } from "./node";
import { Scene3D, nodeIdAt, liveRow, NO_RATIO_SOURCE, requireOpen, requireOwn } from "./state";
import { markStructureChanged, markMoved, resetWorld } from "./changes";

function freshNode(kind: NodeKind, payload: int32): Object3D {
	return {
		kind: kind, layers: DEFAULT_LAYERS, renderOrder: 0, payload: payload, name: "", children: [],
	};
}

const FRESH_FLAGS: BitSet<NodeFlag> =
	(0 as BitSet<NodeFlag>).incl(NodeFlag.Visible).incl(NodeFlag.PosChanged);

export function newSlot(
	scene: Scene3D, kind: NodeKind, parent: int32, payload: int32, local: Transform3D,
): NodeId3D {
	const node: Object3D = freshNode(kind, payload);
	const index: int32 = claim(scene.slots);
	if (index == (scene.nodes.length as int32)) {
		scene.nodes.push(node);
		scene.parents.push(parent);
		scene.flags.push(FRESH_FLAGS);
		scene.locals.push(local);
		scene.worlds.push(identity());
		scene.worldChanges.push(scene.worldPass + 1);
		scene.stack.push(NO_NODE_3D);
		scene.stackSources.push(NO_RATIO_SOURCE);
	} else {
		scene.nodes[index] = node;
		scene.parents[index] = parent;
		scene.flags[index] = FRESH_FLAGS;
		scene.locals[index] = local;
		scene.resetWorld(index);
	}
	scene.markMoved(index);
	return scene.nodeIdAt(index);
}

export function parentRow(scene: Scene3D, parent: NodeId3D | null, call: string): int32 {
	scene.requireOpen(call);
	if (parent === null) { return NO_NODE_3D; }
	scene.requireOwn(parent, call);
	return scene.liveRow(parent, call);
}

export function linkChild(scene: Scene3D, parent: int32, child: int32): void {
	if (parent != NO_NODE_3D) { scene.nodes[parent].children.push(child); }
	markStructureChanged(scene);
}

export function connectedRow(scene: Scene3D, index: int32): boolean {
	let at: int32 = index;
	while (at != NO_NODE_3D) {
		if (at == scene.root) { return true; }
		at = scene.parents[at];
	}
	return false;
}

export function addGroup(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
): NodeId3D {
	const under: int32 = parentRow(scene, parent, "addGroup");
	const id: NodeId3D = newSlot(scene, NodeKind.Group, under, NO_NODE_3D, local);
	linkChild(scene, under, id.index);
	return id;
}

export function unlink(scene: Scene3D, index: int32): void {
	const parent: int32 = scene.parents[index];
	if (parent == NO_NODE_3D) { return; }
	const count: int32 = scene.nodes[parent].children.length as int32;
	for (let i = 0; i < count; i++) {
		if (scene.nodes[parent].children[i] != index) { continue; }
		for (let j = i; j < count - 1; j++) {
			scene.nodes[parent].children[j] = scene.nodes[parent].children[j + 1];
		}
		scene.nodes[parent].children.pop();
		break;
	}
	scene.parents[index] = NO_NODE_3D;
}

function stopOnMove(call: string, reason: string): void {
	console.log(`void3d: ${call} ${reason}`);
	unreachable;
}

function placeNode(
	scene: Scene3D, parent: NodeId3D, node: NodeId3D, before: NodeId3D | null, call: string,
): void {
	scene.requireOpen(call);
	scene.requireOwn(parent, call);
	scene.requireOwn(node, call);
	const under: int32 = scene.liveRow(parent, call);
	const row: int32 = scene.liveRow(node, call);
	if (row == scene.root) { stopOnMove(call, "asked to attach the scene root"); }
	for (let at = under; at != NO_NODE_3D; at = scene.parents[at]) {
		if (at == row) { stopOnMove(call, "would form a cycle"); }
	}
	if (before !== null) {
		scene.requireOwn(before, call);
		const target: int32 = scene.liveRow(before, call);
		if (scene.parents[target] != under) {
			stopOnMove(call, "before node has another parent");
		}
		if (target == row) { return; }
	}
	unlink(scene, row);
	let position: int32 = scene.nodes[under].children.length as int32;
	if (before !== null) {
		for (let i = 0; i < position; i++) {
			if (scene.nodes[under].children[i] == before.index) { position = i; break; }
		}
	}
	const tail: int32 = scene.nodes[under].children.length as int32;
	scene.nodes[under].children.push(row);
	for (let i = tail; i > position; i--) {
		scene.nodes[under].children[i] = scene.nodes[under].children[i - 1];
	}
	scene.nodes[under].children[position] = row;
	scene.parents[row] = under;
	scene.flags[row] = scene.flags[row].incl(NodeFlag.PosChanged);
	scene.markMoved(row);
	if (!connectedRow(scene, under)) {
		const count: int32 = collectSubtree(scene, row);
		for (let i = 0; i < count; i++) {
			const child: int32 = scene.stack[i];
			scene.resetWorld(child);
			scene.flags[child] = scene.flags[child].incl(NodeFlag.PosChanged);
		}
	}
	markStructureChanged(scene);
}

export function attach(scene: Scene3D, parent: NodeId3D, node: NodeId3D): void {
	placeNode(scene, parent, node, null, "attach");
}

// The node and its subtree leave the drawn tree without being freed, as a node addGroup made with
// no parent.
export function detach(scene: Scene3D, id: NodeId3D): void {
	scene.requireOpen("detach");
	scene.requireOwn(id, "detach");
	const row: int32 = scene.liveRow(id, "detach");
	if (row == scene.root) { stopOnMove("detach", "asked to detach the scene root"); }
	if (scene.parents[row] == NO_NODE_3D) { return; }
	unlink(scene, row);
	const count: int32 = collectSubtree(scene, row);
	for (let i = 0; i < count; i++) {
		const child: int32 = scene.stack[i];
		scene.resetWorld(child);
		scene.flags[child] = scene.flags[child].incl(NodeFlag.PosChanged);
	}
	scene.posChanged = true;
	markStructureChanged(scene);
}

export function insertBefore(
	scene: Scene3D, parent: NodeId3D, node: NodeId3D, before: NodeId3D,
): void {
	placeNode(scene, parent, node, before, "insertBefore");
}

// `index` and every node under it into scene.stack, parents before children; answers how many.
export function collectSubtree(scene: Scene3D, index: int32): int32 {
	scene.stack[0] = index;
	let read: int32 = 0;
	let written: int32 = 1;
	while (read < written) {
		const at: int32 = scene.stack[read];
		read = read + 1;
		for (const child of scene.nodes[at].children) {
			scene.stack[written] = child;
			written = written + 1;
		}
	}
	return written;
}
