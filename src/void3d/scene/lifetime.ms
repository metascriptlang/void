import { Vec3, vec3, identity } from "../../math/math3d";
import { PassState, passState } from "../../gpu/door";
import { DrawContext } from "../draw/context";
import { Slots, LAST_GENERATION, vacate } from "../slots";
import { CullingCollider } from "../frustum";
import { ItemCulls } from "../itemCull";
import { NO_NODE_3D, NodeKind, Transform3D, NodeId3D } from "./node";
import { Scene3D, stopOnClosed } from "./state";
import { markStructureChanged } from "./changes";
import { newSlot } from "./tree";
import { releasePayload } from "./remove";
import { checkPins } from "./pins";

let sceneSerials: int32 = 0;

export function create(this typeof Scene3D, context: DrawContext): Scene3D {
	context.requireOpen("Scene3D.create");
	if (sceneSerials == LAST_GENERATION) {
		console.log("void3d: Scene3D.create has no serial left for a new scene");
		unreachable;
	}
	sceneSerials = sceneSerials + 1;
	let scene: Scene3D = {
		serial: sceneSerials,
		context: context,
		nodes: [],
		parents: [],
		flags: [],
		locals: [],
		worlds: [], worldChanges: [], worldPass: 0,
		slots: Slots.empty(),
		meshes: [],
		skinNodes: 0,
		morphNodes: 0,
		lights: [],
		cameras: [],
		activeCamera: null,
		meshOwners: [],
		lightOwners: [],
		lightOrder: [],
		ambientLight: vec3(0.5, 0.5, 0.5),
		stack: [],
		posedJoints: [], posedLocals: [],
		drawNodes: [],
		dirtySlots: [],
		lodSlots: [],
		itemCulls: ItemCulls.create(),
		stackSources: [],
		root: NO_NODE_3D,
		structureChanged: true,
		structureRevision: 1,
		lightNodes: [],
		lightNodesRevision: 0,
		posChanged: true,
		moved: [],
		follows: [],
		followPass: 0,
		retargetRests: new Map<int32, Vec3>(),
		cullingColliders: new Map<int32, CullingCollider>(),
		instancedNodes: [],
		closed: false,
	};
	const root: NodeId3D = newSlot(
		scene, NodeKind.Group, NO_NODE_3D, NO_NODE_3D, Transform3D.identity(),
	);
	scene.root = root.index;
	return scene;
}

function ownedRows(scene: Scene3D): int32 {
	const slots: int32 = scene.slots.generations.length as int32;
	for (let i = 0; i < slots; i++) {
		scene.stack[i] = scene.slots.retired[i] ? NO_NODE_3D : i;
	}
	for (const index of scene.slots.free) { scene.stack[index] = NO_NODE_3D; }
	let count: int32 = 0;
	for (let i = 0; i < slots; i++) {
		if (scene.stack[i] == NO_NODE_3D || i == scene.root) { continue; }
		scene.stack[count] = i;
		count = count + 1;
	}
	return count;
}

export function closeScene(scene: Scene3D): void {
	if (scene.closed) { stopOnClosed("closeScene"); }
	if (passState() != PassState.None) {
		console.log("void3d: closeScene with a pass open; endPass ends it");
		unreachable;
	}
	const count: int32 = ownedRows(scene);
	checkPins(scene, count, "closeScene");
	for (let i = 0; i < count; i++) {
		const index: int32 = scene.stack[i];
		scene.nodes[index].children = [];
		scene.parents[index] = NO_NODE_3D;
		scene.worlds[index] = identity();
		releasePayload(scene, index);
		vacate(scene.slots, index);
	}
	scene.nodes[scene.root].children = [];
	scene.closed = true;
	markStructureChanged(scene);
}
