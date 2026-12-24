// Joints that swing behind their parent: tests/oracle/dynamicJoint3d.cases holds the motion to
// Heaps; these hold what the scene and the app see of it.

import { Vec3, eulerQuat, vec3 } from "../math/math3d";
import { DrawContext } from "../void3d/draw";
import {
	DynamicJoint, DynamicJoints, DynamicJointsError, advance, create, on,
} from "../void3d/dynamicJoints";
import {
	NodeId3D, Scene3D, Transform3D, addGroup, attach, remove, setAnimatedLocal, setLocal, syncWorld,
} from "../void3d/scene";

const FRAME: float32 = 0.016666668;
const STEP_THEN_SHOW: int32 = 2;

struct Tail {
	scene: Scene3D;
	body: NodeId3D;
	bones: Vec<NodeId3D>;
}

function tail(): Tail {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	const body = addGroup(scene, scene.rootId(), Transform3D.identity());
	let bones: Vec<NodeId3D> = [];
	let over: NodeId3D = body;
	for (let i = 0; i < 3; i++) {
		over = addGroup(scene, over, Transform3D.fromTranslation(vec3(0.0, 1.0, 0.0)));
		bones.push(over);
	}
	return { scene: scene, body: body, bones: bones };
}

function swinging(node: NodeId3D): DynamicJoint {
	return { ...DynamicJoint.on(node), resistance: 0.0, damping: 0.1, stiffness: 0.1 };
}

function made(scene: Scene3D, joints: Readonly<Span<DynamicJoint>>): DynamicJoints {
	const joined = DynamicJoints.create(scene, joints);
	if (!joined.ok) { unreachable; }
	return joined.value;
}

function placeOf(scene: Scene3D, node: NodeId3D): Vec3 {
	const _synced: int32 = syncWorld(scene);
	const world = scene.worlds[node.index];
	return vec3(world.m41, world.m42, world.m43);
}

test "a joint trails a body that moves and comes to rest under it, its length kept" {
	const t = tail();
	const joints = made(t.scene, [swinging(t.bones[1]), swinging(t.bones[2])]);
	assert joints.advance(FRAME).ok;
	setLocal(t.scene, t.body, Transform3D.fromTranslation(vec3(1.0, 0.0, 0.0)));
	for (let i = 0; i < STEP_THEN_SHOW; i++) { assert joints.advance(FRAME).ok; }
	const first: Vec3 = placeOf(t.scene, t.bones[2]);
	assert first.x > 0.0 && first.x < 0.9;
	for (let i = 0; i < 20; i++) {
		assert joints.advance(FRAME).ok;
		const reach = (placeOf(t.scene, t.bones[2]) - placeOf(t.scene, t.bones[1])).length();
		assert Math.abs(reach - 1.0) < 0.001;
	}
	for (let i = 0; i < 600; i++) { assert joints.advance(FRAME).ok; }
	const settled: Vec3 = placeOf(t.scene, t.bones[2]);
	assert Math.abs(settled.x - 1.0) < 0.001 && Math.abs(settled.y - 3.0) < 0.001;
}

test "joints at rest move no node" {
	const t = tail();
	const joints = made(t.scene, [swinging(t.bones[1]), swinging(t.bones[2])]);
	for (let i = 0; i < 4; i++) { assert joints.advance(FRAME).ok; }
	const _settled: int32 = syncWorld(t.scene);
	const pass = t.scene.worldPass;
	for (let i = 0; i < 4; i++) { assert joints.advance(FRAME).ok; }
	assert syncWorld(t.scene) == 0 && t.scene.worldPass == pass;
}

test "the turn given to a parent does not build up, whether an animation writes it or not" {
	const pose: Transform3D = { ...Transform3D.fromTranslation(vec3(0.0, 1.0, 0.0)), rotation: eulerQuat(0.0, 0.0, 0.3) };
	let ends: Vec<Vec3> = [];
	for (const animated of [false, true]) {
		const t = tail();
		const joints = made(t.scene, [{ ...swinging(t.bones[1]), globalForce: vec3(2.0, 0.0, 0.0) }]);
		setAnimatedLocal(t.scene, t.bones[0], pose);
		for (let i = 0; i < 300; i++) {
			if (animated) { setAnimatedLocal(t.scene, t.bones[0], pose); }
			assert joints.advance(FRAME).ok;
		}
		ends.push(placeOf(t.scene, t.bones[2]));
	}
	assert (ends[0] - ends[1]).length() < 0.0001;
}

test "a parent of two joints is not turned" {
	const t = tail();
	const other = addGroup(t.scene, t.bones[0], Transform3D.fromTranslation(vec3(1.0, 0.0, 0.0)));
	const joints = made(t.scene, [swinging(t.bones[1]), swinging(other)]);
	const before = t.scene.locals[t.bones[0].index];
	assert joints.advance(FRAME).ok;
	setLocal(t.scene, t.body, Transform3D.fromTranslation(vec3(1.0, 0.0, 0.0)));
	for (let i = 0; i < STEP_THEN_SHOW; i++) { assert joints.advance(FRAME).ok; }
	assert t.scene.locals[t.bones[0].index] == before;
	assert t.scene.locals[t.bones[1].index].position.x < -0.5;
}

test "a joint given in any order steps after its parent, and one moved to a new parent follows it" {
	const t = tail();
	const u = tail();
	const down = made(t.scene, [swinging(t.bones[1]), swinging(t.bones[2])]);
	const up = made(u.scene, [swinging(u.bones[2]), swinging(u.bones[1])]);
	assert down.advance(FRAME).ok && up.advance(FRAME).ok;
	for (const each of [t, u]) {
		setLocal(each.scene, each.body, Transform3D.fromTranslation(vec3(1.0, 0.0, 0.0)));
	}
	for (let i = 0; i < 5; i++) { assert down.advance(FRAME).ok && up.advance(FRAME).ok; }
	assert placeOf(t.scene, t.bones[2]) == placeOf(u.scene, u.bones[2]);
	const away = addGroup(t.scene, t.scene.rootId(), Transform3D.fromTranslation(vec3(9.0, 0.0, 0.0)));
	attach(t.scene, away, t.bones[2]);
	for (let i = 0; i < 600; i++) { assert down.advance(FRAME).ok; }
	assert Math.abs(placeOf(t.scene, t.bones[2]).x - 9.0) < 0.001;
}

test "a bad setting, a node given twice, a root and a removed node are refused" {
	const t = tail();
	const twice = DynamicJoints.create(t.scene, [swinging(t.bones[1]), swinging(t.bones[1])]);
	assert !twice.ok && twice.error == DynamicJointsError.Joint;
	const root = DynamicJoints.create(t.scene, [swinging(t.scene.rootId())]);
	assert !root.ok && root.error == DynamicJointsError.Joint;
	const wild = DynamicJoints.create(t.scene, [{ ...swinging(t.bones[1]), damping: 1.5 }]);
	assert !wild.ok && wild.error == DynamicJointsError.Setting;
	const joints = made(t.scene, [swinging(t.bones[2])]);
	const late = joints.advance(-1.0);
	assert !late.ok && late.error == DynamicJointsError.Delta;
	remove(t.scene, t.bones[2]);
	const gone = joints.advance(FRAME);
	assert !gone.ok && gone.error == DynamicJointsError.Joint;
}
