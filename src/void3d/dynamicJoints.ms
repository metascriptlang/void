// h3d.scene.Skin.DynamicJointData (h3d/scene/Skin.hx:83-226 @61ac399b): joints that swing behind the
// body, for a tail, hair or a strip of cloth. Made while the skeleton stands at rest, and advanced
// after the frame's animation and before the renderer:
//
//     const tail = DynamicJoints.create(scene, bones.map((bone) => DynamicJoint.on(bone)));
//     const moved = tail.advance(dt);

import {
	Mat4, Quat, Vec3, conjugate, identity, identityQuat, inverseAffine, multiplyAffine, position,
	quatBetween, slerp, vec3,
} from "../math/math3d";
import { NO_NODE_3D, NodeFlag, NodeId3D, Scene3D, Transform3D, isLive, syncWorld } from "./scene";
import { markMoved } from "./scene/changes";

// h3d.anim.DynamicJoint (h3d/anim/Skin.hx:41-70), with its defaults: a joint that stands still.
export struct DynamicJoint {
	node: NodeId3D;
	// Added to the speed each step, in world units a second: gravity or wind.
	globalForce: Vec3;
	// How much of the force the joint withstands, 0 to 1.
	resistance: float32;
	// How much of its speed a step takes, 0 to 1.
	damping: float32;
	// How far a step brings it back to its place at rest, 0 to 1.
	stiffness: float32;
	// How far it may leave its distance from its parent, 0 to 1.
	slackness: float32;
	// Axes of the parent it does not move along.
	lockX: boolean;
	lockY: boolean;
	lockZ: boolean;
	// Swings from its animated pose; otherwise the animation does not reach the joint.
	additive: boolean;
}

export enum DynamicJointsError {
	// A node that is gone, given twice, or has no parent.
	Joint,
	// A setting outside 0 to 1, or a force that is not finite.
	Setting,
	Delta,
}

// A node's local as the app or its animation last wrote it, under the one written here.
struct PosedNode {
	base: Transform3D;
	written: Transform3D;
}

interface JointState {
	readonly joint: DynamicJoint;
	readonly rest: Transform3D;
	parent: int32;
	// The state of the parent when it swings too, else -1.
	above: int32;
	// Turns the parent to look at the joint, its only one.
	turnsParent: boolean;
	started: boolean;
	speed: Vec3;
	// The joint's world at the last step, and its place under its parent there and one step before.
	target: Mat4;
	shape: Transform3D;
	from: Vec3;
	fromTurn: Quat;
	toTurn: Quat;
	// This frame's: the world before the joint's own turn, the turn, and the parent's.
	world: Mat4;
	turn: Quat;
	parentTurn: Quat;
	own: PosedNode;
	parentPose: PosedNode;
}

export interface DynamicJoints {
	readonly scene: Scene3D;
	states: Vec<JointState>;
	// The states with every parent before its children.
	order: Vec<int32>;
	linkedRevision: uint64;
	owedSeconds: float64;
}

const STEP_SECONDS: float64 = 1.0 / 60.0;
const SLEEPS_BELOW: float32 = 0.0001;
const STOPS_ABOVE: float32 = 1000000.0;

export function on(this typeof DynamicJoint, node: NodeId3D): DynamicJoint {
	return {
		node: node, globalForce: vec3(0.0, 0.0, 0.0), resistance: 1.0, damping: 1.0, stiffness: 1.0,
		slackness: 0.0, lockX: false, lockY: false, lockZ: false, additive: false,
	};
}

@inline function isPart(value: float32): boolean { return value >= 0.0 && value <= 1.0; }

function hasGoodSettings(this joint: Readonly<DynamicJoint>): boolean {
	const force = joint.globalForce;
	return isPart(joint.resistance) && isPart(joint.damping) && isPart(joint.stiffness) &&
		isPart(joint.slackness) && Number.isFinite(force.x + force.y + force.z);
}

export function create(
	this typeof DynamicJoints, scene: Scene3D, joints: Readonly<Span<DynamicJoint>>,
): Result<DynamicJoints, DynamicJointsError> {
	let made: DynamicJoints = {
		scene: scene, states: [], order: [], linkedRevision: 0, owedSeconds: STEP_SECONDS,
	};
	for (const joint of joints) {
		if (!joint.hasGoodSettings()) { return Result.err(DynamicJointsError.Setting); }
		if (!isLive(scene, joint.node) || made.stateOf(joint.node.index) >= 0) {
			return Result.err(DynamicJointsError.Joint);
		}
		const rest: Transform3D = scene.locals[joint.node.index];
		made.states.push({
			joint: joint, rest: rest, parent: NO_NODE_3D, above: -1, turnsParent: false,
			started: false, speed: vec3(0.0, 0.0, 0.0), target: identity(), shape: rest,
			from: rest.position, fromTurn: identityQuat(), toTurn: identityQuat(),
			world: identity(), turn: identityQuat(), parentTurn: identityQuat(),
			own: { base: rest, written: rest }, parentPose: { base: rest, written: rest },
		});
	}
	if (!made.link()) { return Result.err(DynamicJointsError.Joint); }
	return Result.ok(made);
}

function stateOf(this joints: DynamicJoints, row: int32): int32 {
	return joints.states.findIndex((state) => state.joint.node.index == row) as int32;
}

// Finds the parents again after the tree changed.
function link(this joints: DynamicJoints): boolean {
	const scene: Scene3D = joints.scene;
	let depths: Vec<int32> = [];
	joints.order.length = 0;
	for (let k: int32 = 0; k < (joints.states.length as int32); k++) {
		const state: JointState = joints.states[k];
		if (!isLive(scene, state.joint.node)) { return false; }
		const parent: int32 = scene.parents[state.joint.node.index];
		if (parent == NO_NODE_3D) { return false; }
		if (state.parent != parent) {
			state.parentPose = { base: scene.locals[parent], written: scene.locals[parent] };
		}
		state.parent = parent;
		state.above = joints.stateOf(parent);
		state.turnsParent = !scene.flags[parent].has(NodeFlag.Follows) && jointsUnder(joints, parent) == 1;
		let depth: int32 = 0;
		for (let at = parent; at != NO_NODE_3D; at = scene.parents[at]) { depth++; }
		let place: int32 = k;
		while (place > 0 && depths[place - 1] > depth) { place--; }
		depths.splice(place, 0, depth);
		joints.order.splice(place, 0, k);
	}
	joints.linkedRevision = scene.structureRevision;
	return true;
}

function jointsUnder(joints: DynamicJoints, parent: int32): int32 {
	let count: int32 = 0;
	for (const child of joints.scene.nodes[parent].children) {
		if (joints.scene.flags[child].has(NodeFlag.Joint) || joints.stateOf(child) >= 0) { count++; }
	}
	return count;
}

// A transform someone else wrote since is the new base.
function baseOf(scene: Scene3D, row: int32, ref posed: PosedNode): Transform3D {
	if (scene.locals[row] != posed.written) { posed.base = scene.locals[row]; }
	return posed.base;
}

function write(scene: Scene3D, row: int32, ref posed: PosedNode, local: Transform3D): void {
	posed.written = local;
	if (scene.locals[row] == local) { return; }
	scene.locals[row] = local;
	scene.markMoved(row);
}

// The parent's world without the turn this gave it.
function parentWorld(joints: DynamicJoints, state: JointState): Mat4 {
	const scene: Scene3D = joints.scene;
	if (state.above >= 0) { return joints.states[state.above].world; }
	if (!state.turnsParent) { return scene.worlds[state.parent]; }
	const local: Mat4 = baseOf(scene, state.parent, state.parentPose).toMatrix();
	const over: int32 = scene.parents[state.parent];
	if (over == NO_NODE_3D || scene.flags[state.parent].has(NodeFlag.IgnoreParentTransform)) {
		return local;
	}
	return local.multiplyAffine(scene.worlds[over]);
}

// DynamicJointData.updateJoint and updateParentRotation. The parent's scale is taken as uniform.
function step(this state: JointState, own: Transform3D, over: Mat4, overTarget: Mat4): void {
	const joint: DynamicJoint = state.joint;
	const place: Vec3 = state.target.position();
	const pivot: Vec3 = overTarget.position();
	const under: Mat4 = overTarget.inverseAffine();
	const world: Mat4 = own.toMatrix().multiplyAffine(over);
	state.speed = (state.speed + joint.globalForce.scaled(1.0 - joint.resistance)).scaled(1.0 - joint.damping);
	const speedSquared: float32 = state.speed.lengthSquared();
	let next: Vec3 = place;
	if (speedSquared > SLEEPS_BELOW) { next = next + state.speed.scaled(STEP_SECONDS as float32); }
	if (speedSquared > STOPS_ABOVE) { state.speed = vec3(0.0, 0.0, 0.0); }
	next = next.lerp(state.rest.position * overTarget, joint.stiffness);
	const scale: float32 = vec3(overTarget.m11, overTarget.m12, overTarget.m13).length();
	const taut: Vec3 = pivot +
		(next - pivot).normalized().scaled(state.rest.position.length() * scale);
	next = taut.lerp(next, joint.slackness);
	let local: Vec3 = next * under;
	const still: Vec3 = world.position() * under;
	if (joint.lockX) { local.x = still.x; }
	if (joint.lockY) { local.y = still.y; }
	if (joint.lockZ) { local.z = still.z; }
	next = local * overTarget;
	state.speed = (state.speed + (next - place).scaled((1.0 / STEP_SECONDS) as float32)).scaled(0.5);
	state.target = { ...world, m41: next.x, m42: next.y, m43: next.z };
	state.from = state.shape.position;
	state.shape = { ...own, position: local };
	state.fromTurn = state.toTurn;
	if (state.turnsParent) {
		state.toTurn = quatBetween(state.rest.position.normalized(), (next * over.inverseAffine()).normalized());
	}
}

function start(this state: JointState, own: Transform3D, over: Mat4): void {
	state.started = true;
	state.target = own.toMatrix().multiplyAffine(over);
	state.shape = own;
	state.from = own.position;
}

// Moves the joints by `dt` seconds, and writes them and the parents they turn into the scene. As in
// Heaps the joints step 60 times a second and at most once a call, and between two steps a frame
// shows the way from one to the other.
export function advance(this joints: DynamicJoints, dt: float32): Result<void, DynamicJointsError> {
	const scene: Scene3D = joints.scene;
	if (!Number.isFinite(dt) || dt < 0.0) { return Result.err(DynamicJointsError.Delta); }
	if (joints.linkedRevision != scene.structureRevision && !joints.link()) {
		return Result.err(DynamicJointsError.Joint);
	}
	joints.owedSeconds += dt;
	const steps: boolean = joints.owedSeconds >= STEP_SECONDS;
	joints.owedSeconds -= Math.floor(joints.owedSeconds / STEP_SECONDS) * STEP_SECONDS;
	const along: float32 = (joints.owedSeconds / STEP_SECONDS) as float32;
	const _synced: int32 = syncWorld(scene);
	for (const k of joints.order) {
		const state: JointState = joints.states[k];
		const row: int32 = state.joint.node.index;
		const own: Transform3D = state.joint.additive ? baseOf(scene, row, state.own) : state.rest;
		const over: Mat4 = parentWorld(joints, state);
		if (!state.started) { state.start(own, over); }
		if (steps) { state.step(own, over, state.above < 0 ? over : joints.states[state.above].target); }
		const shown: Transform3D = { ...state.shape, position: state.from.lerp(state.shape.position, along) };
		state.world = shown.toMatrix().multiplyAffine(over);
		state.turn = identityQuat();
		state.parentTurn = state.turnsParent
			? state.fromTurn.slerp(state.toTurn, along) : identityQuat();
		if (state.above >= 0) { joints.states[state.above].turn = state.parentTurn; }
	}
	for (const k of joints.order) {
		const state: JointState = joints.states[k];
		const back: Quat = state.parentTurn.conjugate();
		const at: Vec3 = state.from.lerp(state.shape.position, along);
		write(scene, state.joint.node.index, state.own, {
			position: at * back.toMatrix(), rotation: back * state.shape.rotation * state.turn,
			scale: state.shape.scale,
		});
		if (state.turnsParent && state.above < 0) {
			const base: Transform3D = state.parentPose.base;
			write(scene, state.parent, state.parentPose, { ...base, rotation: base.rotation * state.parentTurn });
		}
	}
	return Result.ok(null);
}
