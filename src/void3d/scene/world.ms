import { Vec3, Mat4, multiplyAffine, inverseAffine } from "../../math/math3d";
import { stop } from "../stop";
import { Bounds3D, addBounds, transformed } from "../bounds";
import { NodeFlag, NO_NODE_3D, NodeKind, NodeId3D, toMatrix } from "./node";
import { ItemWrite, MeshInstance } from "./tables";
import { SceneError, Scene3D, isLive, stopOnClosed } from "./state";
import { connectedRow } from "./tree";
import { followAt } from "./placement";
import { queueItemWrite } from "./changes";

export function worldOf(this scene: Scene3D, id: NodeId3D): Result<Mat4, SceneError> {
	if (!scene.isLive(id)) { return Result.err(SceneError.StaleNode); }
	if (!connectedRow(scene, id.index)) { return Result.err(SceneError.DetachedNode); }
	return Result.ok(scene.worlds[id.index]);
}

// h3d.scene.Object.syncRec, minus the animation and culling-collider machinery M6 has no use for.
// `calcAbsPos` is `local * parent` in row-vector order, Heaps' `multiply3x4inline`
// (Object.hx:772); a moved node propagates `posChanged` to its whole subtree and clears it on the
// way down (Object.hx:833-841). Heaps visits every node; this starts at the moved rows and
// descends only below the topmost one of each chain, as Bevy's `propagate_parent_transforms`
// descends from the changed roots. A moved row with a moved ancestor is reached from that
// ancestor, and one cut off from the scene root waits: `placeNode` lists it again on attach.
// A node that ignores its parent is not reached through a parent's move, so a moved row under
// it waits for the next round over the list. A follower is always moved, as h3d's `posChanged`
// getter answers for one (Object.hx:269), and is placed after its target.
//
// Allocates nothing: the descent stack is `scene.stack`, sized when nodes were added.
export function syncWorld(scene: Scene3D): int32 {
	if (scene.closed) { stopOnClosed("syncWorld"); }
	const following: boolean = (scene.follows.length as int32) > 0;
	if (scene.root == NO_NODE_3D || (!scene.posChanged && !following)) { return 0; }
	scene.posChanged = false;
	scene.worldPass += 1;
	let synced: int32 = 0;
	const listed: int32 = scene.moved.length as int32;
	let skipped: boolean = true;
	while (skipped) {
		skipped = false;
		for (let k = 0; k < listed; k++) {
			const row: int32 = scene.moved[k];
			if (!scene.flags[row].has(NodeFlag.PosChanged)) { continue; }
			let top: int32 = row;
			let above: boolean = false;
			for (let at = scene.parents[row]; at != NO_NODE_3D; at = scene.parents[at]) {
				if (scene.flags[at].has(NodeFlag.PosChanged)) { above = true; break; }
				top = at;
			}
			if (above || top != scene.root) { continue; }
			synced = synced + descend(scene, row, skipped);
		}
	}
	scene.moved.length = 0;
	if (following) {
		scene.followPass = scene.followPass + 1;
		for (let k = 0; k < (scene.follows.length as int32); k++) {
			synced = synced + syncFollower(scene, k);
		}
	}
	return synced;
}

// Recomputes `row` and its subtree. A node that ignores its parent and did not move itself keeps
// its world and its subtree's, and sets `skipped`.
function descend(scene: Scene3D, row: int32, ref skipped: boolean): int32 {
	let synced: int32 = 0;
	let depth: int32 = 0;
	scene.stack[depth] = row;
	depth = depth + 1;
	while (depth > 0) {
		depth = depth - 1;
		const index: int32 = scene.stack[depth];
		const flags: BitSet<NodeFlag> = scene.flags[index];
		if (index != row && flags.has(NodeFlag.IgnoreParentTransform) &&
			!flags.has(NodeFlag.PosChanged)) {
			skipped = true;
			continue;
		}
		const local: Mat4 = scene.locals[index].toMatrix();
		const parent: int32 = scene.parents[index];
		if (flags.has(NodeFlag.Follows)) {
			scene.worlds[index] = followedWorld(scene, index, local);
		} else if (parent == NO_NODE_3D || flags.has(NodeFlag.IgnoreParentTransform)) {
			scene.worlds[index] = local;
		} else {
			scene.worlds[index] = local.multiplyAffine(scene.worlds[parent]);
		}
		if (flags.has(NodeFlag.Joint)) { scene.worldChanges[index] = scene.worldPass; }
		scene.flags[index] = flags.excl(NodeFlag.PosChanged);
		synced = synced + 1;
		scene.queueItemWrite(index, ItemWrite.World);
		for (let at = (scene.nodes[index].children.length as int32) - 1; at >= 0; at--) {
			scene.stack[depth] = scene.nodes[index].children[at];
			depth = depth + 1;
		}
	}
	return synced;
}

// h3d.scene.Object.calcAbsPos under `follow` (Object.hx:762-770): the target's world stands for the
// parent's, or with `followPositionOnly` the parent's world with the target's translation added
// to the node's own position.
function followedWorld(scene: Scene3D, index: int32, local: Mat4): Mat4 {
	const target: Mat4 = scene.worlds[scene.follows[followAt(scene, index)].target];
	if (!scene.flags[index].has(NodeFlag.FollowPositionOnly)) {
		return local.multiplyAffine(target);
	}
	const parent: int32 = scene.parents[index];
	const base: Mat4 =
		parent == NO_NODE_3D ? local : local.multiplyAffine(scene.worlds[parent]);
	const own: Vec3 = scene.locals[index].position;
	return { ...base, m41: own.x + target.m41, m42: own.y + target.m42, m43: own.z + target.m43 };
}

function syncFollower(scene: Scene3D, k: int32): int32 {
	if (scene.follows[k].pass == scene.followPass) { return 0; }
	if (scene.follows[k].visiting) {
		stop("syncWorld found followers whose targets follow each other");
	}
	const node: int32 = scene.follows[k].node;
	if (!connectedRow(scene, node)) { return 0; }
	scene.follows[k].visiting = true;
	let synced: int32 = syncFollowersAbove(scene, scene.follows[k].target);
	synced = synced + syncFollowersAbove(scene, scene.parents[node]);
	scene.follows[k].visiting = false;
	scene.follows[k].pass = scene.followPass;
	let skipped: boolean = false;
	scene.flags[node] = scene.flags[node].incl(NodeFlag.PosChanged);
	return synced + descend(scene, node, skipped);
}

function syncFollowersAbove(scene: Scene3D, row: int32): int32 {
	let synced: int32 = 0;
	for (let at = row; at != NO_NODE_3D; at = scene.parents[at]) {
		if (scene.flags[at].has(NodeFlag.Follows)) {
			synced = synced + syncFollower(scene, followAt(scene, at));
		}
	}
	return synced;
}

// h3d.scene.Object.getBounds (Object.hx:447) with no `relativeTo`: the world box of every mesh in
// `id`'s subtree, a hidden child's subtree left out, as of the last sync.
export function subtreeBounds(this scene: Scene3D, id: NodeId3D): Result<Bounds3D, SceneError> {
	if (!scene.isLive(id)) { return Result.err(SceneError.StaleNode); }
	if (!connectedRow(scene, id.index)) { return Result.err(SceneError.DetachedNode); }
	let bounds: Bounds3D = Bounds3D.empty();
	let depth: int32 = 0;
	scene.stack[depth] = id.index;
	depth = depth + 1;
	while (depth > 0) {
		depth = depth - 1;
		const index: int32 = scene.stack[depth];
		if (scene.nodes[index].kind == NodeKind.Mesh) {
			const instance: MeshInstance = scene.meshes[scene.nodes[index].payload];
			const skin = instance.skinGeometry;
			if (skin !== null) {
				addBounds(bounds, skin.bounds);
			} else if (instance.instances !== null) {
				addBounds(bounds, instance.instanceBounds);
			} else {
				const morphed = instance.morphed;
				const local: Bounds3D = morphed !== null ? morphed.bounds :
					scene.context.meshData[instance.mesh.index].bounds;
				addBounds(bounds, local.transformed(scene.worlds[index]));
			}
		}
		for (const child of scene.nodes[index].children) {
			if (!scene.flags[child].has(NodeFlag.Visible)) { continue; }
			scene.stack[depth] = child;
			depth = depth + 1;
		}
	}
	return Result.ok(bounds);
}

// h3d.scene.Object.globalToLocal (Object.hx:424): a world point in `id`'s own space, as of the
// last sync.
export function globalToLocal(
	this scene: Scene3D, id: NodeId3D, point: Vec3,
): Result<Vec3, SceneError> {
	const world: Mat4 = try scene.worldOf(id);
	return Result.ok(point * world.inverseAffine());
}
