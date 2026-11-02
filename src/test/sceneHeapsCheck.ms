import { Vec3, vec3, Mat4, eulerQuat } from "../math/math3d";
import { DrawContext } from "../void3d/draw";
import { Bounds3D } from "../void3d/bounds";
import {
	Scene3D,
	NodeId3D,
	Transform3D,
	SceneError,
	addGroup,
	addMeshNode,
	setLocal,
	setVisible,
	remove,
	syncWorld,
	setIgnoreParentTransform,
	setFollow,
	setFollowPositionOnly,
	NO_NODE_ID,
} from "../void3d/scene";
import { approx } from "./helpers";
import { contextOf } from "./drawHelpers";

const QUARTER: float32 = 1.5707963;

function at(x: float32, y: float32, z: float32): Transform3D {
	return Transform3D.fromTranslation(vec3(x, y, z));
}

function near(a: Vec3, x: float32, y: float32, z: float32): boolean {
	return approx(a.x, x) && approx(a.y, y) && approx(a.z, z);
}

function placed(scene: Scene3D, id: NodeId3D): Vec3 {
	const world: Result<Mat4, SceneError> = scene.worldOf(id);
	if (!world.ok) { unreachable; }
	return vec3(world.value.m41, world.value.m42, world.value.m43);
}

function unitBoxMesh(
	scene: Scene3D, context: DrawContext, parent: NodeId3D, local: Transform3D,
): NodeId3D {
	const added: Result<NodeId3D, SceneError> = addMeshNode(
		scene, parent, local, context.meshAt(0), context.materialAt(0),
	);
	return added.ok ? added.value : NO_NODE_ID;
}

function unitBoxContext(): DrawContext {
	const context: DrawContext = contextOf(1, 1);
	context.meshData[0].bounds = Bounds3D.fromPoints(vec3(-1.0, -1.0, -1.0), vec3(1.0, 1.0, 1.0));
	return context;
}

test "subtree bounds join every mesh's world box and leave a hidden child's subtree out" {
	const context: DrawContext = unitBoxContext();
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D = addGroup(scene, scene.rootId(), at(10.0, 0.0, 0.0));
	const _right: NodeId3D = unitBoxMesh(scene, context, group, at(1.0, 0.0, 0.0));
	const back: NodeId3D = addGroup(scene, group, at(0.0, 0.0, -4.0));
	const _deep: NodeId3D = unitBoxMesh(scene, context, back, at(-1.0, 0.0, 0.0));
	const hidden: NodeId3D = addGroup(scene, group, at(0.0, 50.0, 0.0));
	const _far: NodeId3D = unitBoxMesh(scene, context, hidden, Transform3D.identity());
	setVisible(scene, hidden, false);
	const _synced: int32 = syncWorld(scene);
	const bounds: Result<Bounds3D, SceneError> = scene.subtreeBounds(group);
	assert bounds.ok;
	if (!bounds.ok) { return; }
	assert near(bounds.value.min, 8.0, -1.0, -5.0);
	assert near(bounds.value.max, 12.0, 1.0, 1.0);
	const lone: Result<Bounds3D, SceneError> = scene.subtreeBounds(back);
	assert lone.ok;
	if (lone.ok) {
		assert near(lone.value.min, 8.0, -1.0, -5.0) && near(lone.value.max, 10.0, 1.0, -3.0);
	}
}

test "subtree bounds of a turned mesh are its rotated box, of a group alone empty" {
	const context: DrawContext = unitBoxContext();
	const scene: Scene3D = Scene3D.create(context);
	const turned: Transform3D = {
		position: vec3(0.0, 0.0, 0.0),
		rotation: eulerQuat(0.0, QUARTER, 0.0),
		scale: vec3(2.0, 1.0, 1.0),
	};
	const mesh: NodeId3D = unitBoxMesh(scene, context, scene.rootId(), turned);
	const group: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	const _synced: int32 = syncWorld(scene);
	const bounds: Result<Bounds3D, SceneError> = scene.subtreeBounds(mesh);
	assert bounds.ok;
	if (bounds.ok) {
		assert near(bounds.value.min, -1.0, -1.0, -2.0) && near(bounds.value.max, 1.0, 1.0, 2.0);
	}
	const empty: Result<Bounds3D, SceneError> = scene.subtreeBounds(group);
	assert empty.ok;
	if (empty.ok) { assert empty.value.isEmpty(); }
	assert remove(scene, group) == 1;
	const stale: Result<Bounds3D, SceneError> = scene.subtreeBounds(group);
	assert !stale.ok;
	if (!stale.ok) { assert stale.error == SceneError.StaleNode; }
}

test "globalToLocal undoes the parent's turn and translation" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const parent: NodeId3D = addGroup(scene, scene.rootId(), {
		position: vec3(1.0, 0.0, 0.0),
		rotation: eulerQuat(0.0, QUARTER, 0.0),
		scale: vec3(1.0, 1.0, 1.0),
	});
	const child: NodeId3D = addGroup(scene, parent, at(0.0, 2.0, 0.0));
	const _synced: int32 = syncWorld(scene);
	const local: Result<Vec3, SceneError> = scene.globalToLocal(child, vec3(1.0, 2.0, -1.0));
	assert local.ok;
	if (local.ok) { assert near(local.value, 1.0, 0.0, 0.0); }
	const origin: Result<Vec3, SceneError> = scene.globalToLocal(child, placed(scene, child));
	assert origin.ok;
	if (origin.ok) { assert near(origin.value, 0.0, 0.0, 0.0); }
}

test "a node that ignores its parent is placed by its local transform alone" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const parent: NodeId3D = addGroup(scene, scene.rootId(), at(5.0, 0.0, 0.0));
	const free: NodeId3D = addGroup(scene, parent, at(1.0, 0.0, 0.0));
	const below: NodeId3D = addGroup(scene, free, at(0.0, 1.0, 0.0));
	setIgnoreParentTransform(scene, free, true);
	assert syncWorld(scene) == 4;
	assert near(placed(scene, free), 1.0, 0.0, 0.0);
	assert near(placed(scene, below), 1.0, 1.0, 0.0);
	setIgnoreParentTransform(scene, free, false);
	assert syncWorld(scene) == 2;
	assert near(placed(scene, free), 6.0, 0.0, 0.0);
	assert near(placed(scene, below), 6.0, 1.0, 0.0);
}

test "a parent's move skips a child that ignores it, and the child's own move does not" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const parent: NodeId3D = addGroup(scene, scene.rootId(), at(5.0, 0.0, 0.0));
	const free: NodeId3D = addGroup(scene, parent, at(1.0, 0.0, 0.0));
	const below: NodeId3D = addGroup(scene, free, at(0.0, 1.0, 0.0));
	setIgnoreParentTransform(scene, free, true);
	assert syncWorld(scene) == 4;
	setLocal(scene, parent, at(9.0, 0.0, 0.0));
	assert syncWorld(scene) == 1;
	assert near(placed(scene, free), 1.0, 0.0, 0.0);
	setLocal(scene, free, at(2.0, 0.0, 0.0));
	assert syncWorld(scene) == 2;
	assert near(placed(scene, below), 2.0, 1.0, 0.0);
}

test "a row moved under a skipped child that ignores its parent syncs, whatever the write order" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const parent: NodeId3D = addGroup(scene, scene.rootId(), at(5.0, 0.0, 0.0));
	const free: NodeId3D = addGroup(scene, parent, at(1.0, 0.0, 0.0));
	const below: NodeId3D = addGroup(scene, free, at(0.0, 1.0, 0.0));
	setIgnoreParentTransform(scene, free, true);
	assert syncWorld(scene) == 4;
	setLocal(scene, below, at(0.0, 3.0, 0.0));
	setLocal(scene, parent, at(7.0, 0.0, 0.0));
	assert syncWorld(scene) == 2;
	assert near(placed(scene, below), 1.0, 3.0, 0.0);
	setLocal(scene, parent, at(8.0, 0.0, 0.0));
	setLocal(scene, below, at(0.0, 4.0, 0.0));
	assert syncWorld(scene) == 2;
	assert near(placed(scene, below), 1.0, 4.0, 0.0);
	assert near(placed(scene, parent), 8.0, 0.0, 0.0);
}

test "a follower takes its target's world as its parent's, and follows it when it moves" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const carrier: NodeId3D = addGroup(scene, scene.rootId(), at(10.0, 0.0, 0.0));
	const target: NodeId3D = addGroup(scene, carrier, {
		position: vec3(0.0, 0.0, 2.0),
		rotation: eulerQuat(0.0, QUARTER, 0.0),
		scale: vec3(1.0, 1.0, 1.0),
	});
	const holder: NodeId3D = addGroup(scene, scene.rootId(), at(-50.0, 0.0, 0.0));
	const follower: NodeId3D = addGroup(scene, holder, at(1.0, 0.0, 0.0));
	const tip: NodeId3D = addGroup(scene, follower, at(0.0, 1.0, 0.0));
	setFollow(scene, follower, target);
	const _synced: int32 = syncWorld(scene);
	assert near(placed(scene, follower), 10.0, 0.0, 1.0);
	assert near(placed(scene, tip), 10.0, 1.0, 1.0);
	setLocal(scene, target, {
		position: vec3(0.0, 0.0, 4.0),
		rotation: eulerQuat(0.0, QUARTER, 0.0),
		scale: vec3(1.0, 1.0, 1.0),
	});
	const _target: int32 = syncWorld(scene);
	assert near(placed(scene, follower), 10.0, 0.0, 3.0);
	setLocal(scene, carrier, at(20.0, 0.0, 0.0));
	const _carrier: int32 = syncWorld(scene);
	assert near(placed(scene, follower), 20.0, 0.0, 3.0);
	assert near(placed(scene, tip), 20.0, 1.0, 3.0);
	setLocal(scene, holder, at(-90.0, 0.0, 0.0));
	const _holder: int32 = syncWorld(scene);
	assert near(placed(scene, follower), 20.0, 0.0, 3.0);
}

test "a follower is synced every frame with its subtree, and the rest of a still tree is not" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const target: NodeId3D = addGroup(scene, scene.rootId(), at(3.0, 0.0, 0.0));
	const follower: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	const _tip: NodeId3D = addGroup(scene, follower, at(0.0, 1.0, 0.0));
	const _other: NodeId3D = addGroup(scene, target, at(0.0, 0.0, 1.0));
	setFollow(scene, follower, target);
	const _first: int32 = syncWorld(scene);
	assert syncWorld(scene) == 2;
	setFollow(scene, follower, null);
	assert syncWorld(scene) == 2;
	assert near(placed(scene, follower), 0.0, 0.0, 0.0);
	assert syncWorld(scene) == 0;
	assert scene.follows.length == 0;
}

test "a follower that keeps only its target's position keeps its parent's turn" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const turned: NodeId3D = addGroup(scene, scene.rootId(), {
		position: vec3(0.0, 0.0, 0.0),
		rotation: eulerQuat(0.0, QUARTER, 0.0),
		scale: vec3(1.0, 1.0, 1.0),
	});
	const target: NodeId3D = addGroup(scene, scene.rootId(), {
		position: vec3(3.0, 4.0, 5.0),
		rotation: eulerQuat(QUARTER, 0.0, 0.0),
		scale: vec3(3.0, 3.0, 3.0),
	});
	const follower: NodeId3D = addGroup(scene, turned, at(1.0, 0.0, 0.0));
	const tip: NodeId3D = addGroup(scene, follower, at(1.0, 0.0, 0.0));
	setFollow(scene, follower, target);
	setFollowPositionOnly(scene, follower, true);
	const _synced: int32 = syncWorld(scene);
	assert near(placed(scene, follower), 4.0, 4.0, 5.0);
	assert near(placed(scene, tip), 4.0, 4.0, 4.0);
}

test "a follower of a follower is placed after it, whichever was linked first" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const target: NodeId3D = addGroup(scene, scene.rootId(), at(1.0, 0.0, 0.0));
	const middle: NodeId3D = addGroup(scene, scene.rootId(), at(0.0, 1.0, 0.0));
	const middleChild: NodeId3D = addGroup(scene, middle, at(0.0, 0.0, 1.0));
	const last: NodeId3D = addGroup(scene, scene.rootId(), at(0.0, 0.0, 0.0));
	setFollow(scene, last, middleChild);
	setFollow(scene, middle, target);
	const _synced: int32 = syncWorld(scene);
	assert near(placed(scene, last), 1.0, 1.0, 1.0);
	setLocal(scene, target, at(5.0, 0.0, 0.0));
	const _moved: int32 = syncWorld(scene);
	assert near(placed(scene, last), 5.0, 1.0, 1.0);
}

test "removing a target ends the follow, and removing a follower drops its link" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const target: NodeId3D = addGroup(scene, scene.rootId(), at(4.0, 0.0, 0.0));
	const holder: NodeId3D = addGroup(scene, scene.rootId(), at(0.0, 2.0, 0.0));
	const follower: NodeId3D = addGroup(scene, holder, at(1.0, 0.0, 0.0));
	setFollow(scene, follower, target);
	const _synced: int32 = syncWorld(scene);
	assert near(placed(scene, follower), 5.0, 0.0, 0.0);
	assert remove(scene, target) == 1;
	assert scene.follows.length == 0;
	const _after: int32 = syncWorld(scene);
	assert near(placed(scene, follower), 1.0, 2.0, 0.0);
	const other: NodeId3D = addGroup(scene, scene.rootId(), at(0.0, 0.0, 9.0));
	setFollow(scene, follower, other);
	assert remove(scene, holder) == 2;
	assert scene.follows.length == 0;
	assert syncWorld(scene) == 1;
	assert syncWorld(scene) == 0;
}
