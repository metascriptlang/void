import { MotionValue } from "pulse/src/document";
import { MotionTarget } from "pulse/src/target";
import { NodeRef, Scene2D } from "../../void2d/node";
import { NodeId3D, Scene3D } from "../../void3d/scene";
import { NodeBinding, readNode, writeNode } from "./nodeBinding";
import { ObjectBinding, ObjectRotation, readObject, writeObject } from "./objectBinding";

struct NodeTarget {
	node: NodeRef;
	target: MotionTarget;
}

struct ObjectTarget {
	id: NodeId3D;
	target: MotionTarget;
}

const FIRST_PRUNE: int32 = 64;

class NodeRegistry {
	scene: Scene2D;
	targets: Map<string, NodeTarget> = new Map<string, NodeTarget>();
	pruneAt: int32 = FIRST_PRUNE;

	constructor(scene: Scene2D) {
		this.scene = scene;
	}
}

class ObjectRegistry {
	scene: Scene3D;
	targets: Map<string, ObjectTarget> = new Map<string, ObjectTarget>();
	rotations: Map<string, ObjectRotation> = new Map<string, ObjectRotation>();
	pruneAt: int32 = FIRST_PRUNE;

	constructor(scene: Scene3D) {
		this.scene = scene;
	}
}

let nodeRegistries: NodeRegistry[] = [];
let objectRegistries: ObjectRegistry[] = [];

function slotKey(index: int32, generation: int32): string {
	return index.toString() + ":" + generation.toString();
}

function nodeRegistry(scene: Scene2D): NodeRegistry {
	nodeRegistries = nodeRegistries.filter((r: NodeRegistry): boolean => !r.scene.closed);
	for (const r of nodeRegistries) {
		if (r.scene === scene) { return r; }
	}
	const r = new NodeRegistry(scene);
	nodeRegistries.push(r);
	return r;
}

function objectRegistry(scene: Scene3D): ObjectRegistry {
	objectRegistries = objectRegistries.filter((r: ObjectRegistry): boolean => !r.scene.closed);
	for (const r of objectRegistries) {
		if (r.scene === scene) { return r; }
	}
	const r = new ObjectRegistry(scene);
	objectRegistries.push(r);
	return r;
}

function pruneNodes(r: NodeRegistry): void {
	if (r.targets.size < r.pruneAt) { return; }
	const live = new Map<string, NodeTarget>();
	for (const [key, entry] of r.targets) {
		if (entry.node.isLive()) { live.set(key, entry); }
	}
	r.targets = live;
	r.pruneAt = Math.max(FIRST_PRUNE, 2 * live.size) as int32;
}

function pruneObjects(r: ObjectRegistry): void {
	if (r.targets.size + r.rotations.size < r.pruneAt) { return; }
	const live = new Map<string, ObjectTarget>();
	for (const [key, entry] of r.targets) {
		if (r.scene.isLive(entry.id)) { live.set(key, entry); }
	}
	const turning = new Map<string, ObjectRotation>();
	for (const [key, rotation] of r.rotations) {
		if (r.scene.isLive(rotation.id)) { turning.set(key, rotation); }
	}
	r.targets = live;
	r.rotations = turning;
	r.pruneAt = Math.max(FIRST_PRUNE, 2 * (live.size + turning.size)) as int32;
}

export function nodeTarget(b: NodeBinding): MotionTarget {
	const r = nodeRegistry(b.node.scene);
	pruneNodes(r);
	const id = b.node.id;
	const key = slotKey(id.index, id.generation) + ":" + (b.property as int32).toString();
	const found = r.targets.get(key);
	if (found !== null) { return found.target; }
	const target = new MotionTarget(
		(): MotionValue => readNode(b),
		(value: MotionValue): void => { writeNode(b, value); },
	);
	r.targets.set(key, { node: b.node, target });
	return target;
}

export function objectTarget(b: ObjectBinding): MotionTarget {
	const r = objectRegistry(b.scene);
	pruneObjects(r);
	const key = slotKey(b.id.index, b.id.generation) + ":" + (b.property as int32).toString();
	const found = r.targets.get(key);
	if (found !== null) { return found.target; }
	const target = new MotionTarget(
		(): MotionValue => readObject(b),
		(value: MotionValue): void => { writeObject(b, value); },
	);
	r.targets.set(key, { id: b.id, target });
	return target;
}

export function objectRotation(scene: Scene3D, id: NodeId3D): ObjectRotation {
	const r = objectRegistry(scene);
	const key = slotKey(id.index, id.generation);
	const found = r.rotations.get(key);
	if (found !== null) { return found; }
	const rotation = new ObjectRotation(scene, id);
	r.rotations.set(key, rotation);
	return rotation;
}
