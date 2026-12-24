import { detachSkin } from "../skinPose";
import { DrawContext } from "../draw/context";
import { MaterialId } from "../draw/handles";
import { unpinMaterial } from "../draw/materials";
import { unpinMesh } from "../draw/meshHolders";
import { vacate } from "../slots";
import { NO_NODE_3D, NodeKind, NodeId3D } from "./node";
import { MeshInstance } from "./tables";
import { Scene3D, nodeIdAt, liveRow } from "./state";
import { markStructureChanged } from "./changes";
import { forgetCamera } from "./cameras";
import { unlink, collectSubtree } from "./tree";
import { checkPins } from "./pins";
import { releaseMorph } from "./morphPath";
import { forgetFollows } from "./placement";

export function releasePayload(scene: Scene3D, index: int32): void {
	const row: int32 = scene.nodes[index].payload;
	match (scene.nodes[index].kind) {
		NodeKind.Mesh => {
			releaseMeshHolds(scene, index, row);
			dropMeshRow(scene, row);
		},
		NodeKind.Light => { dropLightRow(scene, row); },
		NodeKind.Group => { forgetCamera(scene, index); },
	};
	scene.nodes[index].payload = NO_NODE_3D;
}

// A mesh node unpins its mesh and material; remove checked the pins first (checkPins). A freed id
// holds no pin: whoever freed it took the node's.
function releaseMeshHolds(scene: Scene3D, index: int32, row: int32): void {
	const context: DrawContext = scene.context;
	if (scene.meshes[row].morph !== null) {
		scene.morphNodes -= 1;
		releaseMorph(scene, row);
	}
	const instance: MeshInstance = scene.meshes[row];
	const skin = instance.skinGeometry;
	if (skin !== null) {
		scene.skinNodes -= 1;
		skin.pose.detachSkin();
	}
	if (context.hasMesh(instance.mesh) && !unpinMesh(context, instance.mesh).ok) { unreachable; }
	const run = instance.instances;
	if (run !== null) {
		if (context.hasMesh(run.stream) && !unpinMesh(context, run.stream).ok) { unreachable; }
		scene.instancedNodes.splice(scene.instancedNodes.indexOf(index) as int32, 1);
	}
	const material: MaterialId = instance.material;
	if (context.hasMaterial(material) && !unpinMaterial(context, material).ok) { unreachable; }
}

function dropMeshRow(scene: Scene3D, row: int32): void {
	const last: int32 = (scene.meshes.length as int32) - 1;
	const mover: int32 = scene.meshOwners[last];
	scene.meshes[row] = scene.meshes[last];
	scene.meshOwners[row] = mover;
	scene.nodes[mover].payload = row;
	scene.meshes.pop();
	scene.meshOwners.pop();
}

function dropLightRow(scene: Scene3D, row: int32): void {
	const last: int32 = (scene.lights.length as int32) - 1;
	const mover: int32 = scene.lightOwners[last];
	scene.lights[row] = scene.lights[last];
	scene.lightOwners[row] = mover;
	scene.nodes[mover].payload = row;
	scene.lights.pop();
	scene.lightOwners.pop();
}

// Frees `id` and everything under it; their ids go stale (slots.ms), and each mesh node unpins its
// mesh and material.
export function remove(scene: Scene3D, id: NodeId3D): int32 {
	return removeNode(scene, id, "remove");
}

function removeNode(scene: Scene3D, id: NodeId3D, call: string): int32 {
	const row: int32 = scene.liveRow(id, call);
	if (row == scene.root) {
		console.log("void3d: remove asked of the scene root; removeChildren empties it");
		unreachable;
	}
	const count: int32 = collectSubtree(scene, row);
	checkPins(scene, count, call);
	unlink(scene, id.index);
	for (let k = 0; k < count; k++) {
		const index: int32 = scene.stack[k];
		scene.nodes[index].children = [];
		scene.parents[index] = NO_NODE_3D;
		if ((scene.follows.length as int32) > 0) { forgetFollows(scene, index); }
		scene.retargetRests.delete(index);
		scene.cullingColliders.delete(index);
		releasePayload(scene, index);
		vacate(scene.slots, index);
	}
	markStructureChanged(scene);
	return count;
}

// h3d.scene.Object.removeChildren: every node under `id` goes, and `id` stays.
export function removeChildren(scene: Scene3D, id: NodeId3D): int32 {
	return emptyRow(scene, scene.liveRow(id, "removeChildren"), "removeChildren");
}

function emptyRow(scene: Scene3D, row: int32, call: string): int32 {
	let removed: int32 = 0;
	while ((scene.nodes[row].children.length as int32) > 0) {
		const child: NodeId3D = scene.nodeIdAt(scene.nodes[row].children[0]);
		removed = removed + removeNode(scene, child, call);
	}
	return removed;
}
