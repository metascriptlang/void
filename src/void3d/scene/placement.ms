import { Vec3 } from "../../math/math3d";
import { NodeFlag, NO_NODE_3D, Transform3D, NodeId3D } from "./node";
import { FollowLink } from "./tables";
import { Scene3D, liveRow, requireOpen, requireOwn } from "./state";
import { markMoved } from "./changes";

// Heaps' `posChanged`: writing a transform marks only this node, and the descent propagates it.
export function setLocal(scene: Scene3D, id: NodeId3D, local: Transform3D): void {
	const row: int32 = scene.liveRow(id, "setLocal");
	scene.locals[row] = local;
	scene.flags[row] = scene.flags[row].incl(NodeFlag.PosChanged);
	scene.markMoved(row);
}

// h3d.anim.Skin.Joint.retargetAnim: an animation moves the node with the translation it has now,
// its default, and takes only the clip's rotation and scale, so a clip made for one skeleton plays
// on another of other proportions.
export function setRetargetAnim(scene: Scene3D, id: NodeId3D, retarget: boolean): void {
	const row: int32 = scene.liveRow(id, "setRetargetAnim");
	if (retarget) {
		scene.retargetRests.set(row, scene.locals[row].position);
	} else {
		scene.retargetRests.delete(row);
	}
}

// setLocal for an animation's pose, which a retargeted node takes without its translation. A clip
// that writes a node the value it has moves nothing, so a held pose costs no walk, skin or upload.
export function setAnimatedLocal(scene: Scene3D, id: NodeId3D, pose: Transform3D): void {
	const row: int32 = scene.liveRow(id, "setAnimatedLocal");
	const rest: Vec3 | null =
		scene.retargetRests.size == 0 ? null : scene.retargetRests.get(row);
	const local: Transform3D = rest === null ? pose : { ...pose, position: rest };
	if (scene.locals[row] == local) { return; }
	setLocal(scene, id, local);
}

export function followAt(scene: Scene3D, node: int32): int32 {
	const count: int32 = scene.follows.length as int32;
	for (let k = 0; k < count; k++) {
		if (scene.follows[k].node == node) { return k; }
	}
	console.log(`void3d: node ${node} is marked as following but has no follow link`);
	unreachable;
}

// True when `row`'s world is computed from `node`'s: `node` is `row` or above it, or above a
// target that `row` or one of its ancestors follows.
function dependsOn(scene: Scene3D, row: int32, node: int32): boolean {
	for (let at = row; at != NO_NODE_3D; at = scene.parents[at]) {
		if (at == node) { return true; }
		if (scene.flags[at].has(NodeFlag.Follows) &&
			dependsOn(scene, scene.follows[followAt(scene, at)].target, node)) {
			return true;
		}
	}
	return false;
}

// h3d.scene.Object.ignoreParentTransform (Object.hx:134, 285): the node's world is its local
// transform.
export function setIgnoreParentTransform(scene: Scene3D, id: NodeId3D, ignore: boolean): void {
	const row: int32 = scene.liveRow(id, "setIgnoreParentTransform");
	if (scene.flags[row].has(NodeFlag.IgnoreParentTransform) == ignore) { return; }
	const flags: BitSet<NodeFlag> = scene.flags[row];
	scene.flags[row] = ignore ?
		flags.incl(NodeFlag.IgnoreParentTransform).incl(NodeFlag.PosChanged) :
		flags.excl(NodeFlag.IgnoreParentTransform).incl(NodeFlag.PosChanged);
	scene.markMoved(row);
}

// h3d.scene.Object.follow (Object.hx:217, 724): `id` takes `target`'s world as its parent's from
// the next sync; null ends it. A target that is `id`, under it, or follows something under it
// would make the two wait on each other, and stops. Removing the target ends the follow.
// PENDING3D: follow-ends-on-target-removal
export function setFollow(scene: Scene3D, id: NodeId3D, target: NodeId3D | null): void {
	scene.requireOpen("setFollow");
	scene.requireOwn(id, "setFollow");
	const row: int32 = scene.liveRow(id, "setFollow");
	const flags: BitSet<NodeFlag> = scene.flags[row];
	if (flags.has(NodeFlag.Follows)) { dropFollow(scene, followAt(scene, row)); }
	if (target !== null) {
		scene.requireOwn(target, "setFollow");
		const followed: int32 = scene.liveRow(target, "setFollow");
		if (dependsOn(scene, followed, row)) {
			console.log("void3d: setFollow asked a node to follow itself or a node placed by it");
			unreachable;
		}
		scene.follows.push({ node: row, target: followed, pass: 0, visiting: false });
		scene.flags[row] = scene.flags[row].incl(NodeFlag.Follows);
	}
	scene.flags[row] = scene.flags[row].incl(NodeFlag.PosChanged);
	scene.markMoved(row);
}

// h3d.scene.Object.followPositionOnly (Object.hx:222): only the target's translation is taken,
// and the rotation and scale stay the parent's.
export function setFollowPositionOnly(scene: Scene3D, id: NodeId3D, positionOnly: boolean): void {
	const row: int32 = scene.liveRow(id, "setFollowPositionOnly");
	const flags: BitSet<NodeFlag> = scene.flags[row];
	scene.flags[row] = positionOnly ?
		flags.incl(NodeFlag.FollowPositionOnly) : flags.excl(NodeFlag.FollowPositionOnly);
}

function dropFollow(scene: Scene3D, k: int32): void {
	const node: int32 = scene.follows[k].node;
	scene.flags[node] = scene.flags[node].excl(NodeFlag.Follows);
	const last: int32 = (scene.follows.length as int32) - 1;
	scene.follows[k] = scene.follows[last];
	scene.follows.pop();
}

// Ends every follow `index` is part of, before its row is freed.
export function forgetFollows(scene: Scene3D, index: int32): void {
	let k: int32 = 0;
	while (k < (scene.follows.length as int32)) {
		const link: FollowLink = scene.follows[k];
		if (link.node != index && link.target != index) {
			k = k + 1;
			continue;
		}
		if (link.node != index) {
			scene.flags[link.node] = scene.flags[link.node].incl(NodeFlag.PosChanged);
			scene.markMoved(link.node);
		}
		dropFollow(scene, k);
	}
}
