import { Vec3, vec3, Mat4, eulerQuat } from "../math/math3d";
import {
	LIGHT_DIR_COUNT, LIGHT_FILL_COLORS, LIGHT_FILL_LIGHTS, LIGHT_RECORD_COLOR, LIGHT_RECORD_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import { DrawContext, DrawItem } from "../void3d/draw";
import {
	Scene3D,
	NodeId3D,
	NodeKind,
	Transform3D,
	SceneError,
	LightError,
	LightKind,
	LightInstance,
	setMeshOf,
	NodeFlag,
	NO_NODE_3D,
	addGroup,
	addMeshNode,
	addLightNode,
	addCameraNode,
	addCameraAt,
	cameraViewOf,
	setCameraOf,
	setActiveCamera,
	cameraOf,
	attach,
	detach,
	insertBefore,
	setLocal,
	setLightPower,
	setAmbient,
	setVisible,
	setCulled,
	setInheritCulled,
	setName,
	nameOf,
	findByName,
	remove,
	syncWorld,
	collectDrawList,
	collectLights,
	refresh,
	NO_NODE_ID,
	setLightColor,
	setLightRadius,
	setLightPriority,
} from "../void3d/scene";
import { approx } from "./helpers";
import { contextOf } from "./drawHelpers";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../void3d/camera";

function translationOf(m: Mat4): Vec3 {
	return vec3(m.m41, m.m42, m.m43);
}

function at(x: float32, y: float32, z: float32): Transform3D {
	return Transform3D.fromTranslation(vec3(x, y, z));
}

function near(a: Vec3, x: float32, y: float32, z: float32): boolean {
	return approx(a.x, x) && approx(a.y, y) && approx(a.z, z);
}

// A mesh node under the root, at `where`. A failure comes back as NO_NODE_3D rather than an
// assert, which only a test block may use; every caller checks the index it gets.
function oneMesh(scene: Scene3D, context: DrawContext, where: Vec3, mesh: int32): NodeId3D {
	const added: Result<NodeId3D, SceneError> = addMeshNode(
		scene,
		scene.rootId(),
		Transform3D.fromTranslation(where),
		context.meshAt(mesh),
		context.materialAt(0),
	);
	return added.ok ? added.value : NO_NODE_ID;
}

test "a new scene is one root group and nothing else" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	assert scene.nodeCount() == 1;
	assert scene.root != NO_NODE_3D;
	assert scene.isLive(scene.rootId());
	assert scene.nodes[scene.root].kind == NodeKind.Group;
	assert scene.parents[scene.root] == NO_NODE_3D;
}

test "a child is parented both ways, and the structure is marked" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const child: NodeId3D = oneMesh(scene, context, vec3(1.0, 0.0, 0.0), 7);
	assert scene.nodeCount() == 2;
	assert scene.parents[child.index] == scene.root;
	assert (scene.nodes[scene.root].children.length as int32) == 1;
	assert scene.nodes[scene.root].children[0] == child.index;
	assert scene.structureChanged;
}

test "sync places a child at local times parent, in that order" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.fromTranslation(vec3(10.0, 0.0, 0.0)));
	const child: Result<NodeId3D, SceneError> =
		addMeshNode(
			scene,
			group,
			Transform3D.fromTranslation(vec3(0.0, 2.0, 0.0)),
			context.meshAt(0),
			context.materialAt(0),
		);
	assert child.ok;
	if (!child.ok) { return; }
	const synced: int32 = syncWorld(scene);
	assert synced == 3;
	const world: Result<Mat4, SceneError> = scene.worldOf(child.value);
	assert world.ok;
	if (world.ok) { assert near(translationOf(world.value), 10.0, 2.0, 0.0); }
}

// Heaps' rule: the parent's rotation turns the child's offset, which is what `local * parent`
// in row-vector order means and what `parent * local` would get backwards.
test "a parent's rotation carries its child around, not the other way" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const quarter: float32 = 1.5707963;
	const turned: Transform3D = {
		position: vec3(0.0, 0.0, 0.0),
		rotation: eulerQuat(0.0, quarter, 0.0),
		scale: vec3(1.0, 1.0, 1.0),
	};
	const group: NodeId3D = addGroup(scene, scene.rootId(), turned);
	const child: Result<NodeId3D, SceneError> =
		addMeshNode(
			scene,
			group,
			Transform3D.fromTranslation(vec3(1.0, 0.0, 0.0)),
			context.meshAt(0),
			context.materialAt(0),
		);
	assert child.ok;
	if (!child.ok) { return; }
	const _synced: int32 = syncWorld(scene);
	const world: Result<Mat4, SceneError> = scene.worldOf(child.value);
	assert world.ok;
	// A quarter turn about Y takes +X to -Z in this right-handed, Y-up world.
	if (world.ok) { assert near(translationOf(world.value), 0.0, 0.0, -1.0); }
}

test "a synced tree is clean, and syncing again moves nothing" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const _child: NodeId3D = oneMesh(scene, context, vec3(1.0, 0.0, 0.0), 0);
	assert syncWorld(scene) == 2;
	assert syncWorld(scene) == 0;
}

test "a sync after no setter ran skips the walk, and the next setter brings it back" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const child: NodeId3D = oneMesh(scene, context, vec3(1.0, 0.0, 0.0), 0);
	assert scene.posChanged && syncWorld(scene) == 2 && !scene.posChanged;
	scene.flags[child.index] = scene.flags[child.index].incl(NodeFlag.PosChanged);
	assert syncWorld(scene) == 0;
	setLocal(scene, child, Transform3D.fromTranslation(vec3(3.0, 0.0, 0.0)));
	assert scene.posChanged && syncWorld(scene) == 1;
	const world: Result<Mat4, SceneError> = scene.worldOf(child);
	assert world.ok;
	if (world.ok) { assert near(translationOf(world.value), 3.0, 0.0, 0.0); }
}

test "a move descends only into the subtrees a moved node is under" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const moved: NodeId3D = oneMesh(scene, context, vec3(1.0, 0.0, 0.0), 0);
	const still: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	const below: Result<NodeId3D, SceneError> = addMeshNode(scene, still,
		Transform3D.fromTranslation(vec3(0.0, 2.0, 0.0)), context.meshAt(0), context.materialAt(0));
	assert below.ok;
	if (!below.ok) { return; }
	assert syncWorld(scene) == 4;
	// A flag no setter raised is read only where the walk descends.
	scene.flags[below.value.index] =
		scene.flags[below.value.index].incl(NodeFlag.PosChanged);
	setLocal(scene, moved, Transform3D.fromTranslation(vec3(3.0, 0.0, 0.0)));
	assert syncWorld(scene) == 1;
	setLocal(scene, still, Transform3D.fromTranslation(vec3(5.0, 0.0, 0.0)));
	assert syncWorld(scene) == 2;
	setLocal(scene, below.value, Transform3D.fromTranslation(vec3(0.0, 4.0, 0.0)));
	assert syncWorld(scene) == 1;
	const world: Result<Mat4, SceneError> = scene.worldOf(below.value);
	assert world.ok;
	if (world.ok) { assert near(translationOf(world.value), 5.0, 4.0, 0.0); }
}

test "a moved leaf deep in a tree is the only listed row, and its siblings keep their world" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const high: NodeId3D = addGroup(scene, scene.rootId(), at(1.0, 0.0, 0.0));
	const low: NodeId3D = addGroup(scene, high, at(0.0, 1.0, 0.0));
	const leaf: NodeId3D = addGroup(scene, low, at(0.0, 0.0, 1.0));
	const sibling: NodeId3D = addGroup(scene, low, at(0.0, 0.0, 2.0));
	assert syncWorld(scene) == 5 && scene.moved.length == 0;
	setLocal(scene, leaf, at(0.0, 0.0, 7.0));
	assert scene.moved.length == 1;
	assert syncWorld(scene) == 1 && scene.moved.length == 0;
	const moved: Result<Mat4, SceneError> = scene.worldOf(leaf);
	const still: Result<Mat4, SceneError> = scene.worldOf(sibling);
	assert moved.ok && still.ok;
	if (moved.ok) { assert near(translationOf(moved.value), 1.0, 1.0, 7.0); }
	if (still.ok) { assert near(translationOf(still.value), 1.0, 1.0, 2.0); }
}

test "a moved parent and a moved child in one frame sync once each, whatever the write order" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	const child: NodeId3D = addGroup(scene, group, at(0.0, 1.0, 0.0));
	assert syncWorld(scene) == 3;
	setLocal(scene, child, Transform3D.fromTranslation(vec3(0.0, 2.0, 0.0)));
	setLocal(scene, group, Transform3D.fromTranslation(vec3(5.0, 0.0, 0.0)));
	assert syncWorld(scene) == 2;
	const world: Result<Mat4, SceneError> = scene.worldOf(child);
	assert world.ok;
	if (world.ok) { assert near(translationOf(world.value), 5.0, 2.0, 0.0); }
}

test "a node removed after it moved is not synced, and its recycled row syncs as the new node" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const gone: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	const keep: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	assert syncWorld(scene) == 3;
	setLocal(scene, gone, Transform3D.fromTranslation(vec3(9.0, 0.0, 0.0)));
	setLocal(scene, keep, Transform3D.fromTranslation(vec3(4.0, 0.0, 0.0)));
	assert remove(scene, gone) == 1;
	assert syncWorld(scene) == 1;
	const fresh: NodeId3D = addGroup(scene, scene.rootId(), at(0.0, 3.0, 0.0));
	assert fresh.index == gone.index;
	setLocal(scene, fresh, at(0.0, 6.0, 0.0));
	assert syncWorld(scene) == 1;
	const world: Result<Mat4, SceneError> = scene.worldOf(fresh);
	assert world.ok;
	if (world.ok) { assert near(translationOf(world.value), 0.0, 6.0, 0.0); }
}

test "moving a parent re-syncs its children and nothing above it" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.identity());
	const child: Result<NodeId3D, SceneError> =
		addMeshNode(
			scene,
			group,
			Transform3D.fromTranslation(vec3(0.0, 1.0, 0.0)),
			context.meshAt(0),
			context.materialAt(0),
		);
	assert child.ok;
	if (!child.ok) { return; }
	assert syncWorld(scene) == 3;
	setLocal(scene, group, Transform3D.fromTranslation(vec3(5.0, 0.0, 0.0)));
	assert syncWorld(scene) == 2;
	const world: Result<Mat4, SceneError> = scene.worldOf(child.value);
	assert world.ok;
	if (world.ok) { assert near(translationOf(world.value), 5.0, 1.0, 0.0); }
}

test "collect emits one item per mesh node, in sibling order" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const _first: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	const _second: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 22);
	const _third: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 33);
	let items: Vec<DrawItem> = [];
	const _synced: int32 = syncWorld(scene);
	assert collectDrawList(scene, items) == 3;
	assert items[0].mesh.index == 11;
	assert items[1].mesh.index == 22;
	assert items[2].mesh.index == 33;
	assert !scene.structureChanged;
}

test "a group contributes no draw item but its children still do" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.identity());
	const under: Result<NodeId3D, SceneError> =
		addMeshNode(
			scene,
			group,
			Transform3D.identity(),
			context.meshAt(5),
			context.materialAt(0),
		);
	assert under.ok;
	let items: Vec<DrawItem> = [];
	const _synced: int32 = syncWorld(scene);
	assert collectDrawList(scene, items) == 1;
	assert items[0].mesh.index == 5;
}

test "collect carries the synced world matrix onto the draw item" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const _mesh: NodeId3D = oneMesh(scene, context, vec3(3.0, 4.0, 5.0), 1);
	let items: Vec<DrawItem> = [];
	const _synced: int32 = syncWorld(scene);
	assert collectDrawList(scene, items) == 1;
	assert near(translationOf(items[0].world), 3.0, 4.0, 5.0);
}

test "an invisible node takes its whole subtree out of the draw list" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.identity());
	assert addMeshNode(
		scene,
		group,
		Transform3D.identity(),
		context.meshAt(1),
		context.materialAt(0),
	).ok;
	assert addMeshNode(
		scene,
		group,
		Transform3D.identity(),
		context.meshAt(2),
		context.materialAt(0),
	).ok;
	const _visible: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 9);
	let items: Vec<DrawItem> = [];
	const _synced: int32 = syncWorld(scene);
	assert collectDrawList(scene, items) == 3;
	setVisible(scene, group, false);
	assert collectDrawList(scene, items) == 1;
	assert items[0].mesh.index == 9;
}

test "refresh rewrites world matrices without rebuilding the list" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const moving: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 4);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 1;
	assert !scene.structureChanged;
	setLocal(scene, moving, Transform3D.fromTranslation(vec3(0.0, 8.0, 0.0)));
	assert refresh(scene, items) == 1;
	assert near(translationOf(items[0].world), 0.0, 8.0, 0.0);
	assert items[0].mesh.index == 4;
	assert !scene.structureChanged;
}

test "a steady refresh fills a list the scene did not collect" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const _first: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	const _second: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 22);
	let collected: Vec<DrawItem> = [];
	assert refresh(scene, collected) == 2;
	let fresh: Vec<DrawItem> = [];
	assert refresh(scene, fresh) == 2;
	assert fresh[0].mesh.index == 11 && fresh[1].mesh.index == 22;
}

test "removing a node takes its subtree with it and unlinks it from its parent" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.identity());
	assert addMeshNode(
		scene,
		group,
		Transform3D.identity(),
		context.meshAt(1),
		context.materialAt(0),
	).ok;
	assert addMeshNode(
		scene,
		group,
		Transform3D.identity(),
		context.meshAt(2),
		context.materialAt(0),
	).ok;
	assert scene.nodeCount() == 4;
	assert remove(scene, group) == 3;
	assert scene.nodeCount() == 1;
	assert (scene.nodes[scene.root].children.length as int32) == 0;
}

test "an id that named a removed node is not live, and its slot's new id is" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const gone: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 1);
	assert scene.isLive(gone);
	assert remove(scene, gone) > 0;
	assert !scene.isLive(gone);
	const fresh: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 2);
	assert fresh.index == gone.index;
	assert fresh.generation != gone.generation;
	assert !scene.isLive(gone);
	assert scene.isLive(fresh);
}

test "the free list hands slots back in LIFO order" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const first: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 1);
	const second: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 2);
	assert remove(scene, first) > 0;
	assert remove(scene, second) > 0;
	const next: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 3);
	assert next.index == second.index;
}

test "an empty scene collects nothing and syncs only its root" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	let items: Vec<DrawItem> = [];
	assert syncWorld(scene) == 1;
	assert collectDrawList(scene, items) == 0;
	assert (items.length as int32) == 0;
}

test "a node culled after collection leaves the list, and does not leave a ghost behind" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const first: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	const _second: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 22);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 2;
	setCulled(scene, first, true);
	assert refresh(scene, items) == 1;
	assert (items.length as int32) == 1;
	assert items[0].mesh.index == 22;
}

test "un-culling a node puts it back without writing past the end" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const first: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	const _second: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 22);
	let items: Vec<DrawItem> = [];
	setCulled(scene, first, true);
	assert refresh(scene, items) == 1;
	setCulled(scene, first, false);
	assert refresh(scene, items) == 2;
	assert items[0].mesh.index == 11;
	assert items[1].mesh.index == 22;
}

test "culling marks the list for a rebuild only when the flag changes" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const first: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 1;
	setCulled(scene, first, false);
	assert !scene.structureChanged;
	setCulled(scene, first, true);
	assert scene.structureChanged;
	assert refresh(scene, items) == 0;
	setCulled(scene, first, true);
	assert !scene.structureChanged;
}

function childMesh(scene: Scene3D, context: DrawContext, parent: NodeId3D, mesh: int32): NodeId3D {
	const added: Result<NodeId3D, SceneError> = addMeshNode(
		scene, parent, Transform3D.identity(), context.meshAt(mesh), context.materialAt(0),
	);
	return added.ok ? added.value : NO_NODE_ID;
}

test "a culled mesh hides only itself, its child mesh is still drawn" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const parent: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	const _child: NodeId3D = childMesh(scene, context, parent, 22);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 2;
	setCulled(scene, parent, true);
	assert refresh(scene, items) == 1;
	assert items[0].mesh.index == 22;
}

test "a culled mesh with inheritCulled ends its subtree, and clearing it brings the child back" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const parent: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	const _child: NodeId3D = childMesh(scene, context, parent, 22);
	let items: Vec<DrawItem> = [];
	setInheritCulled(scene, parent, true);
	setCulled(scene, parent, true);
	assert refresh(scene, items) == 0;
	setInheritCulled(scene, parent, false);
	assert refresh(scene, items) == 1;
	assert items[0].mesh.index == 22;
}

test "inheritCulled does nothing to a node that is not culled, and changes only when written" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const parent: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	const _child: NodeId3D = childMesh(scene, context, parent, 22);
	let items: Vec<DrawItem> = [];
	setInheritCulled(scene, parent, true);
	assert refresh(scene, items) == 2;
	setInheritCulled(scene, parent, true);
	assert !scene.structureChanged;
}

test "a culled mesh still ends its subtree when it is invisible" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const parent: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	const _child: NodeId3D = childMesh(scene, context, parent, 22);
	let items: Vec<DrawItem> = [];
	setCulled(scene, parent, true);
	setVisible(scene, parent, false);
	assert refresh(scene, items) == 0;
}

test "a mesh node can swap which mesh it draws without the structure changing" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const node: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 5);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 1;
	assert items[0].mesh.index == 5;
	assert setMeshOf(scene, node, context.meshAt(9)).ok;
	assert !scene.structureChanged;
	assert refresh(scene, items) == 1;
	assert items[0].mesh.index == 9;
}

test "a hidden subtree comes back when it is shown again" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.identity());
	assert addMeshNode(
		scene,
		group,
		Transform3D.identity(),
		context.meshAt(1),
		context.materialAt(0),
	).ok;
	let items: Vec<DrawItem> = [];
	const _synced: int32 = syncWorld(scene);
	assert collectDrawList(scene, items) == 1;
	setVisible(scene, group, false);
	assert collectDrawList(scene, items) == 0;
	setVisible(scene, group, true);
	assert collectDrawList(scene, items) == 1;
	assert items[0].mesh.index == 1;
}

// Sibling order is draw order, so `detach` closes the gap rather than swapping the tail in.
// Removing an only child never exercises that loop; removing the middle one does.
test "removing a middle child keeps its siblings in order" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const _a: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 10);
	const b: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 20);
	const _c: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 30);
	const _d: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 40);
	assert remove(scene, b) > 0;
	let items: Vec<DrawItem> = [];
	const _synced: int32 = syncWorld(scene);
	assert collectDrawList(scene, items) == 3;
	assert items[0].mesh.index == 10;
	assert items[1].mesh.index == 30;
	assert items[2].mesh.index == 40;
}

test "a removed subtree leaves the draw list" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.identity());
	assert addMeshNode(
		scene,
		group,
		Transform3D.identity(),
		context.meshAt(1),
		context.materialAt(0),
	).ok;
	assert addMeshNode(
		scene,
		group,
		Transform3D.identity(),
		context.meshAt(2),
		context.materialAt(0),
	).ok;
	const kept: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 3);
	let items: Vec<DrawItem> = [];
	const _synced: int32 = syncWorld(scene);
	assert collectDrawList(scene, items) == 3;
	assert remove(scene, group) > 0;
	assert refresh(scene, items) == 1;
	assert items[0].mesh.index == 3;
	assert scene.isLive(kept);
}

test "the questions answer a stale id with an error" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const gone: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 1);
	assert remove(scene, gone) > 0;
	const world: Result<Mat4, SceneError> = scene.worldOf(gone);
	assert !world.ok;
	if (!world.ok) { assert world.error == SceneError.StaleNode; }
	const name: Result<string, SceneError> = scene.nameOf(gone);
	assert !name.ok;
	if (!name.ok) { assert name.error == SceneError.StaleNode; }
	const found: Result<NodeId3D, SceneError> = scene.findByName(gone, "x");
	assert !found.ok;
	if (!found.ok) { assert found.error == SceneError.StaleNode; }
	assert !scene.findByName(scene.rootId(), "x").ok;
}

// ---- names, in the role of h3d.scene.Object.name / getObjectByName ----

test "findByName walks self first, then children in order" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const root: NodeId3D = scene.rootId();
	const _a: NodeId3D = addGroup(scene, root, Transform3D.identity());
	const b: NodeId3D = addGroup(scene, root, Transform3D.identity());
	const _c: NodeId3D = addGroup(scene, b, Transform3D.identity());
	setName(scene, b, "arm");
	setName(scene, root, "root");
	const named: Result<NodeId3D, SceneError> = scene.findByName(root, "arm");
	assert named.ok;
	if (named.ok) { assert named.value.index == b.index; }
	const missed: Result<NodeId3D, SceneError> = scene.findByName(root, "leg");
	assert !missed.ok;
	if (!missed.ok) { assert missed.error == SceneError.NodeNotFound; }
}

test "a name given twice finds the first in walk order, not the last set" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const root: NodeId3D = scene.rootId();
	const first: NodeId3D = addGroup(scene, root, Transform3D.identity());
	const second: NodeId3D = addGroup(scene, root, Transform3D.identity());
	setName(scene, second, "twin");
	setName(scene, first, "twin");
	const named: Result<NodeId3D, SceneError> = scene.findByName(root, "twin");
	assert named.ok;
	if (named.ok) { assert named.value.index == first.index; }
	const deep: Result<NodeId3D, SceneError> = scene.findByName(second, "twin");
	assert deep.ok;
	if (deep.ok) { assert deep.value.index == second.index; }
}

test "nameOf reads back what setName wrote, and a fresh node is unnamed" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const fresh: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.identity());
	const before: Result<string, SceneError> = scene.nameOf(fresh);
	assert before.ok;
	if (before.ok) { assert before.value == ""; }
	setName(scene, fresh, "pet-body");
	const after: Result<string, SceneError> = scene.nameOf(fresh);
	assert after.ok;
	if (after.ok) { assert after.value == "pet-body"; }
}

// ---- lights, in the role of h3d.scene.Light / fwd.DirLight / fwd.PointLight ----

const AMBIENT_AT: int32 = 0;
const DIR_AT: int32 = 4;
const DIR_COLOR_AT: int32 = 8;
const POINT_AT: int32 = LIGHT_UNIFORM_LENGTH;
const COLOR_AT: int32 = POINT_AT + LIGHT_RECORD_COLOR;
const POINT_STRIDE: int32 = LIGHT_RECORD_LENGTH;

function blockOf(): Vec<float32> {
	return [];
}

function holdsRecords(block: Vec<float32>, count: int32): boolean {
	return (block.length as int32) == LIGHT_UNIFORM_LENGTH + count * LIGHT_RECORD_LENGTH;
}

function oneLight(
	scene: Scene3D,
	where: Vec3,
	light: LightInstance,
): NodeId3D {
	return addLightNode(scene, scene.rootId(), Transform3D.fromTranslation(where), light);
}

test "a light node is a node whose payload indexes the lights table" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const light: NodeId3D = oneLight(scene, vec3(1.0, 2.0, 3.0), {
		kind: LightKind.Point,
		color: vec3(1.0, 0.45, 0.16),
		radius: 9.0,
		power: 1.35,
		priority: 0,
	});
	assert scene.nodeCount() == 2;
	assert scene.nodes[light.index].kind == NodeKind.Light;
	assert scene.nodes[light.index].payload == 0;
	assert (scene.lights.length as int32) == 1;
}

function nearAt(block: Vec<float32>, at: int32, x: float32, y: float32, z: float32): boolean {
	return approx(block[at], x) && approx(block[at + 1], y) && approx(block[at + 2], z);
}

test "collectLights writes a point light's world place, color and radius" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const _light: NodeId3D = oneLight(scene, vec3(1.0, 2.0, 3.0), {
		kind: LightKind.Point,
		color: vec3(1.0, 0.45, 0.16),
		radius: 9.0,
		power: 1.35,
		priority: 0,
	});
	let block: Vec<float32> = blockOf();
	const collected: Result<int32, LightError> = collectLights(scene, block);
	assert collected.ok;
	if (collected.ok) { assert collected.value == 1; }
	assert holdsRecords(block, 1);
	assert nearAt(block, POINT_AT, 1.0, 2.0, 3.0);
	assert approx(block[POINT_AT + 3], 1.35);
	assert nearAt(block, COLOR_AT, 1.0, 0.45, 0.16);
	assert approx(block[COLOR_AT + 3], 9.0);
}

test "a point light under a moved parent carries the parent's place" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.fromTranslation(vec3(10.0, 0.0, 0.0)));
	const added: NodeId3D = addLightNode(
		scene,
		group,
		Transform3D.fromTranslation(vec3(0.0, 2.0, 0.0)),
		{
			kind: LightKind.Point,
			color: vec3(1.0, 1.0, 1.0),
			radius: 1.0,
			power: 1.0,
			priority: 0,
		},
	);
	let block: Vec<float32> = blockOf();
	assert collectLights(scene, block).ok;
	assert nearAt(block, POINT_AT, 10.0, 2.0, 0.0);
}

test "a directional light's direction is its front vector negated and normalized" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const quarter: float32 = 1.5707963;
	const turned: Transform3D =
		{ ...Transform3D.identity(), rotation: eulerQuat(0.0, quarter, 0.0) };
	const added: NodeId3D = addLightNode(scene, scene.rootId(), turned, {
		kind: LightKind.Directional,
		color: vec3(1.0, 1.0, 1.0),
		radius: 0.0,
		power: 0.22,
		priority: 100,
	});
	let block: Vec<float32> = blockOf();
	assert collectLights(scene, block).ok;
	assert nearAt(block, DIR_AT, -1.0, 0.0, 0.0);
	assert approx(block[DIR_AT + 3], 0.22);
	assert nearAt(block, DIR_COLOR_AT, 1.0, 1.0, 1.0);
}

test "every point light is a record, in the order the scene holds them, whatever its priority" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const _low: NodeId3D = oneLight(scene, vec3(1.0, 0.0, 0.0), {
		kind: LightKind.Point, color: vec3(1.0, 0.0, 0.0), radius: 1.0, power: 1.0, priority: 0,
	});
	const _high: NodeId3D = oneLight(scene, vec3(2.0, 0.0, 0.0), {
		kind: LightKind.Point, color: vec3(0.0, 1.0, 0.0), radius: 1.0, power: 1.0, priority: 5,
	});
	const _tie: NodeId3D = oneLight(scene, vec3(3.0, 0.0, 0.0), {
		kind: LightKind.Point, color: vec3(0.0, 0.0, 1.0), radius: 1.0, power: 1.0, priority: 0,
	});
	let block: Vec<float32> = blockOf();
	const collected: Result<int32, LightError> = collectLights(scene, block);
	assert collected.ok;
	if (collected.ok) { assert collected.value == 3; }
	assert approx(block[POINT_AT], 1.0);
	assert approx(block[POINT_AT + POINT_STRIDE], 2.0);
	assert approx(block[POINT_AT + 2 * POINT_STRIDE], 3.0);
}

test "light setters reach collectLights for that light alone" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const first: NodeId3D = oneLight(scene, vec3(1.0, 0.0, 0.0), {
		kind: LightKind.Point, color: vec3(1.0, 0.0, 0.0), radius: 1.0, power: 1.0, priority: 5,
	});
	const _second: NodeId3D = oneLight(scene, vec3(2.0, 0.0, 0.0), {
		kind: LightKind.Point, color: vec3(0.0, 1.0, 0.0), radius: 2.0, power: 1.0, priority: 3,
	});
	setLightColor(scene, first, vec3(0.0, 0.0, 1.0));
	setLightRadius(scene, first, 7.0);
	setLightPriority(scene, first, 0);
	let block: Vec<float32> = blockOf();
	const collected: Result<int32, LightError> = collectLights(scene, block);
	assert collected.ok;
	if (collected.ok) { assert collected.value == 2; }
	assert approx(block[POINT_AT], 1.0);
	assert nearAt(block, COLOR_AT, 0.0, 0.0, 1.0);
	assert approx(block[COLOR_AT + 3], 7.0);
	assert approx(block[POINT_AT + POINT_STRIDE], 2.0);
	assert nearAt(block, COLOR_AT + POINT_STRIDE, 0.0, 1.0, 0.0);
	assert approx(block[COLOR_AT + POINT_STRIDE + 3], 2.0);
}

test "a directional light's color setter reaches its block slot" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const sun: NodeId3D = addLightNode(scene, scene.rootId(), Transform3D.identity(), {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0), radius: 0.0, power: 0.5,
		priority: 0,
	});
	setLightColor(scene, sun, vec3(0.2, 0.3, 0.4));
	let block: Vec<float32> = blockOf();
	assert collectLights(scene, block).ok;
	assert nearAt(block, DIR_COLOR_AT, 0.2, 0.3, 0.4);
}

test "lights past the old four slots are all collected, none dropped" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	for (let i = 0; i < 9; i++) {
		const _each: NodeId3D = oneLight(scene, vec3(0.0, 0.0, 0.0), {
			kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 1.0, power: 1.0, priority: 0,
		});
	}
	let block: Vec<float32> = blockOf();
	const collected: Result<int32, LightError> = collectLights(scene, block);
	assert collected.ok;
	if (collected.ok) { assert collected.value == 9; }
	assert holdsRecords(block, 9);
}

test "directional lights after the first are unshadowed fills, up to eight in all" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const _first: NodeId3D = oneLight(scene, vec3(0.0, 0.0, 0.0), {
		kind: LightKind.Directional,
		color: vec3(1.0, 1.0, 1.0),
		radius: 0.0,
		power: 0.2,
		priority: 100,
	});
	const _second: NodeId3D = oneLight(scene, vec3(0.0, 0.0, 0.0), {
		kind: LightKind.Directional,
		color: vec3(1.0, 1.0, 1.0),
		radius: 0.0,
		power: 0.2,
		priority: 50,
	});
	let block: Vec<float32> = blockOf();
	const two: Result<int32, LightError> = collectLights(scene, block);
	assert two.ok;
	assert block[7] == 0.2 && block[LIGHT_DIR_COUNT] == 1.0;
	assert block[LIGHT_FILL_LIGHTS + 2] == -1.0 && block[LIGHT_FILL_LIGHTS + 3] == 0.2;
	assert block[LIGHT_FILL_COLORS] == 1.0 && block[LIGHT_FILL_COLORS + 3] == 0.0;
	for (let i = 0; i < 6; i++) {
		const _fill: NodeId3D = oneLight(scene, vec3(0.0, 0.0, 0.0), {
			kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0), radius: 0.0, power: 0.1,
			priority: 0,
		});
	}
	const eight: Result<int32, LightError> = collectLights(scene, block);
	assert eight.ok && block[LIGHT_DIR_COUNT] == 7.0;
	const _ninth: NodeId3D = oneLight(scene, vec3(0.0, 0.0, 0.0), {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0), radius: 0.0, power: 0.1,
		priority: 0,
	});
	const nine: Result<int32, LightError> = collectLights(scene, block);
	assert !nine.ok;
	if (!nine.ok) { assert nine.error == LightError.TooManyDirectionalLights; }
}

test "an invisible light is not collected" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const light: NodeId3D = oneLight(scene, vec3(1.0, 0.0, 0.0), {
		kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 1.0, power: 1.0, priority: 0,
	});
	setVisible(scene, light, false);
	let block: Vec<float32> = blockOf();
	const collected: Result<int32, LightError> = collectLights(scene, block);
	assert collected.ok;
	if (collected.ok) { assert collected.value == 0; }
	assert holdsRecords(block, 0);
}

test "a light culled or added after a collect is seen by the next collect" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const first: NodeId3D = oneLight(scene, vec3(1.0, 0.0, 0.0), {
		kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 1.0, power: 1.0, priority: 0,
	});
	let block: Vec<float32> = blockOf();
	assert collectLights(scene, block).ok && holdsRecords(block, 1);
	setCulled(scene, first, true);
	assert collectLights(scene, block).ok && holdsRecords(block, 0);
	const _second: NodeId3D = oneLight(scene, vec3(2.0, 0.0, 0.0), {
		kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 1.0, power: 1.0, priority: 0,
	});
	assert collectLights(scene, block).ok && holdsRecords(block, 1);
	setCulled(scene, first, false);
	assert collectLights(scene, block).ok && holdsRecords(block, 2);
}

test "a culled mesh leaves its child light lit, and inheritCulled puts the light out" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const parent: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 11);
	const _light: NodeId3D = addLightNode(scene, parent, Transform3D.identity(), {
		kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 1.0, power: 1.0, priority: 0,
	});
	let block: Vec<float32> = blockOf();
	setCulled(scene, parent, true);
	assert collectLights(scene, block).ok && holdsRecords(block, 1);
	setInheritCulled(scene, parent, true);
	assert collectLights(scene, block).ok && holdsRecords(block, 0);
}

test "ambient comes from the scene and zeroed slots mean unlit" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	setAmbient(scene, vec3(0.33, 0.36, 0.6));
	let block: Vec<float32> = blockOf();
	assert collectLights(scene, block).ok;
	assert nearAt(block, AMBIENT_AT, 0.33, 0.36, 0.6);
	assert approx(block[DIR_AT + 3], 0.0);
}

test "setLightPower moves what the flicker drives" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const light: NodeId3D = oneLight(scene, vec3(0.0, 0.0, 0.0), {
		kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 1.0, power: 1.0, priority: 0,
	});
	setLightPower(scene, light, 1.4);
	let block: Vec<float32> = blockOf();
	assert collectLights(scene, block).ok;
	assert approx(block[POINT_AT + 3], 1.4);
}

// ---- side tables: remove gives rows back ----

test "churning mesh and light nodes keeps both side tables at the live count" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const light: LightInstance = {
		kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 1.0, power: 1.0, priority: 0,
	};
	for (let round = 0; round < 50; round++) {
		const mesh: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), round);
		const lit: NodeId3D = oneLight(scene, vec3(0.0, 0.0, 0.0), light);
		assert remove(scene, mesh) > 0;
		assert remove(scene, lit) > 0;
	}
	assert scene.nodeCount() == 1;
	assert (scene.meshes.length as int32) == 0;
	assert (scene.lights.length as int32) == 0;
	assert (scene.meshOwners.length as int32) == 0;
	assert (scene.lightOwners.length as int32) == 0;
}

test "removing an early mesh node repoints the node whose row moved, and draws the same" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const a: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 10);
	const b: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 20);
	const c: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 30);
	assert remove(scene, a) > 0;
	assert (scene.meshes.length as int32) == 2;
	assert scene.meshes[scene.nodes[b.index].payload].mesh.index == 20;
	assert scene.meshes[scene.nodes[c.index].payload].mesh.index == 30;
	assert setMeshOf(scene, c, context.meshAt(31)).ok;
	assert scene.meshes[scene.nodes[b.index].payload].mesh.index == 20;
	let items: Vec<DrawItem> = [];
	const _synced: int32 = syncWorld(scene);
	assert collectDrawList(scene, items) == 2;
	assert items[0].mesh.index == 20;
	assert items[1].mesh.index == 31;
}

test "removing a subtree gives back every row under it and keeps the rest addressable" {
	const context: DrawContext = contextOf(64, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), Transform3D.identity());
	assert addMeshNode(
		scene,
		group,
		Transform3D.identity(),
		context.meshAt(1),
		context.materialAt(0),
	).ok;
	const light: LightInstance = {
		kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 2.0, power: 0.5, priority: 0,
	};
	const _light: NodeId3D = addLightNode(scene, group, Transform3D.identity(), light);
	assert addMeshNode(
		scene,
		group,
		Transform3D.identity(),
		context.meshAt(2),
		context.materialAt(0),
	).ok;
	const kept: NodeId3D = oneMesh(scene, context, vec3(0.0, 0.0, 0.0), 3);
	const keptLight: NodeId3D = oneLight(scene, vec3(1.0, 2.0, 3.0), { ...light, power: 0.75 });
	assert remove(scene, group) > 0;
	assert (scene.meshes.length as int32) == 1;
	assert (scene.lights.length as int32) == 1;
	assert scene.meshes[scene.nodes[kept.index].payload].mesh.index == 3;
	setLightPower(scene, keptLight, 0.9);
	let block: Vec<float32> = blockOf();
	const collected: Result<int32, LightError> = collectLights(scene, block);
	assert collected.ok;
	if (collected.ok) { assert collected.value == 1; }
	assert approx(block[POINT_AT + 3], 0.9);
	assert nearAt(block, POINT_AT, 1.0, 2.0, 3.0);
}

function cameraRequest(): Camera3D {
	return {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0,
		nearPlane: 0.1, farPlane: 40.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0 },
	};
}

test "a camera binding follows a moving rolled parent through the scene world pass" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const parent: NodeId3D = addGroup(
		scene, scene.rootId(), Transform3D.fromTranslation(vec3(1.0, 2.0, 4.0)),
	);
	const camera: NodeId3D = addCameraNode(
		scene, parent, Transform3D.identity(), cameraRequest(),
	);
	const before: Result<Camera3D, CameraError> = cameraOf(scene, cameraRequest());
	assert before.ok;
	if (before.ok) { assert before.value.position == cameraRequest().position; }
	setActiveCamera(scene, camera);
	const plain: Result<Camera3D, CameraError> = cameraOf(scene, cameraRequest());
	assert plain.ok;
	if (plain.ok) { assert plain.value.position == vec3(1.0, 2.0, 4.0); }
	setLocal(scene, parent, {
		...Transform3D.fromTranslation(vec3(3.0, 1.0, 5.0)),
		rotation: eulerQuat(0.0, 0.0, 0.5), scale: vec3(2.0, 4.0, 8.0),
	});
	const moved: Result<Camera3D, CameraError> = cameraOf(scene, cameraRequest());
	assert moved.ok;
	if (moved.ok) {
		assert moved.value.position == vec3(3.0, 1.0, 5.0);
		const basis = moved.value.basisOf();
		assert basis.right.y > 0.4;
		assert Math.abs(basis.right.lengthSquared() - 1.0) < 1e-5;
	}
	setCameraOf(scene, camera, {
		...cameraRequest(), projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: 0.02, snap: true,
		},
	});
	const changed: Result<Camera3D, CameraError> = cameraOf(scene, cameraRequest());
	assert changed.ok;
	if (changed.ok) {
		const view: Result<CameraView, CameraError> = changed.value.resolve(320, 240);
		assert view.ok;
	}
}

test "a camera node made from a camera's own pose reads that pose back, once" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const posed: Camera3D = {
		position: vec3(2.0, 3.0, -1.0), yaw: 0.7, pitch: 0.4,
		nearPlane: 0.1, farPlane: 40.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0 },
	};
	const node: NodeId3D = addCameraAt(scene, scene.rootId(), posed);
	const read: Result<Camera3D, CameraError> = cameraViewOf(scene, node);
	assert read.ok;
	if (!read.ok) { return; }
	assert read.value.position == posed.position;
	const wanted = posed.basisOf();
	const got = read.value.basisOf();
	assert approx(got.right.x, wanted.right.x) && approx(got.right.y, wanted.right.y);
	assert approx(got.right.z, wanted.right.z) && approx(got.up.x, wanted.up.x);
	assert approx(got.up.y, wanted.up.y) && approx(got.up.z, wanted.up.z);
	assert approx(got.forward.x, wanted.forward.x) && approx(got.forward.y, wanted.forward.y);
	assert approx(got.forward.z, wanted.forward.z);
	assert read.value.nearPlane == 0.1 && read.value.farPlane == 40.0;
	setLocal(scene, node, Transform3D.fromTranslation(vec3(0.0, 0.0, 9.0)));
	const moved: Result<Camera3D, CameraError> = cameraViewOf(scene, node);
	assert moved.ok;
	if (moved.ok) { assert moved.value.position == vec3(0.0, 0.0, 9.0); }
}

test "a removed active camera reports staleness and never reuses a fresh node's matrix" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const camera: NodeId3D = addCameraNode(
		scene, scene.rootId(), Transform3D.identity(), cameraRequest(),
	);
	setActiveCamera(scene, camera);
	assert remove(scene, camera) == 1;
	assert scene.cameras.length == 0;
	const replacement: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	assert replacement.index == camera.index && replacement.generation != camera.generation;
	const stale: Result<Camera3D, CameraError> = cameraOf(scene, cameraRequest());
	assert !stale.ok;
	if (!stale.ok) { assert stale.error == CameraError.StaleCameraNode; }
	setActiveCamera(scene, null);
	const fallback: Result<Camera3D, CameraError> = cameraOf(scene, cameraRequest());
	assert fallback.ok;
	if (fallback.ok) { assert fallback.value.position == cameraRequest().position; }
}

test "detached nodes keep their holds but do not draw light or expose a world" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D = addGroup(
		scene, null, Transform3D.fromTranslation(vec3(10.0, 0.0, 0.0)),
	);
	const mesh: Result<NodeId3D, SceneError> = addMeshNode(
		scene, group, Transform3D.fromTranslation(vec3(2.0, 0.0, 0.0)),
		context.meshAt(0), context.materialAt(0),
	);
	assert mesh.ok;
	if (!mesh.ok) { return; }
	const light: NodeId3D = addLightNode(
		scene, null, Transform3D.fromTranslation(vec3(3.0, 0.0, 0.0)), {
			kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0),
			radius: 1.0, power: 1.0, priority: 0,
		},
	);
	let items: Vec<DrawItem> = [];
	const _synced: int32 = syncWorld(scene);
	assert collectDrawList(scene, items) == 0;
	assert context.meshPinned(context.meshAt(0)) == 1;
	const detached: Result<Mat4, SceneError> = scene.worldOf(mesh.value);
	assert !detached.ok;
	if (!detached.ok) { assert detached.error == SceneError.DetachedNode; }
	let block: Vec<float32> = blockOf();
	const dark: Result<int32, LightError> = collectLights(scene, block);
	assert dark.ok;
	if (dark.ok) { assert dark.value == 0; }
	attach(scene, scene.rootId(), group);
	attach(scene, scene.rootId(), light);
	assert refresh(scene, items) == 1;
	assert near(translationOf(items[0].world), 12.0, 0.0, 0.0);
	const lit: Result<int32, LightError> = collectLights(scene, block);
	assert lit.ok;
	if (lit.ok) { assert lit.value == 1; }
	assert nearAt(block, POINT_AT, 3.0, 0.0, 0.0);
}

test "moving into a detached parent hides the old world until same-frame attachment" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const first: NodeId3D = addGroup(
		scene, scene.rootId(), Transform3D.fromTranslation(vec3(10.0, 0.0, 0.0)),
	);
	const second: NodeId3D = addGroup(
		scene, null, Transform3D.fromTranslation(vec3(20.0, 0.0, 0.0)),
	);
	const mesh: NodeId3D = oneMesh(scene, context, vec3(2.0, 0.0, 0.0), 0);
	attach(scene, first, mesh);
	let items: Vec<DrawItem> = [];
	const _first: int32 = refresh(scene, items);
	assert near(translationOf(items[0].world), 12.0, 0.0, 0.0);
	attach(scene, second, mesh);
	assert refresh(scene, items) == 0;
	const detached: Result<Mat4, SceneError> = scene.worldOf(mesh);
	assert !detached.ok;
	if (!detached.ok) { assert detached.error == SceneError.DetachedNode; }
	assert context.meshPinned(context.meshAt(0)) == 1;
	attach(scene, scene.rootId(), second);
	assert refresh(scene, items) == 1;
	assert near(translationOf(items[0].world), 22.0, 0.0, 0.0);
}

test "same-parent insertBefore changes subtree order without recreating its drawables" {
	const context: DrawContext = contextOf(3, 1);
	const scene: Scene3D = Scene3D.create(context);
	const first: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	const second: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	const third: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	for (const parent of [first, second, third]) {
		const mesh: int32 = parent == first ? 0 : parent == second ? 1 : 2;
		assert addMeshNode(
			scene, parent, Transform3D.identity(), context.meshAt(mesh), context.materialAt(0),
		).ok;
	}
	let items: Vec<DrawItem> = [];
	const _first: int32 = refresh(scene, items);
	insertBefore(scene, scene.rootId(), third, first);
	assert refresh(scene, items) == 3;
	assert items[0].mesh == context.meshAt(2);
	assert items[1].mesh == context.meshAt(0);
	assert items[2].mesh == context.meshAt(1);
	insertBefore(scene, scene.rootId(), first, first);
	const _same: int32 = refresh(scene, items);
	assert items[0].mesh == context.meshAt(2) && items[1].mesh == context.meshAt(0);
	for (let i = 0; i < 3; i++) { assert context.meshPinned(context.meshAt(i)) == 1; }
}

test "a detached camera refuses and its live mount survives moving between parents" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const first: NodeId3D = addGroup(
		scene, scene.rootId(), Transform3D.fromTranslation(vec3(1.0, 0.0, 0.0)),
	);
	const second: NodeId3D = addGroup(
		scene, scene.rootId(), Transform3D.fromTranslation(vec3(-1.0, 1.0, 0.0)),
	);
	const camera: NodeId3D = addCameraNode(
		scene, null, Transform3D.fromTranslation(vec3(0.0, 0.0, 5.0)), cameraRequest(),
	);
	setActiveCamera(scene, camera);
	const detached: Result<Camera3D, CameraError> = cameraOf(scene, cameraRequest());
	assert !detached.ok;
	if (!detached.ok) { assert detached.error == CameraError.DetachedCameraNode; }
	attach(scene, first, camera);
	const before: Result<Camera3D, CameraError> = cameraOf(scene, cameraRequest());
	assert before.ok;
	if (!before.ok) { return; }
	const firstView: Result<CameraView, CameraError> = before.value.resolve(320, 240);
	assert firstView.ok;
	if (!firstView.ok) { return; }
	attach(scene, second, camera);
	const after: Result<Camera3D, CameraError> = cameraOf(scene, cameraRequest());
	assert after.ok;
	if (!after.ok) { return; }
	const secondView: Result<CameraView, CameraError> = after.value.resolve(320, 240);
	assert secondView.ok;
	if (!secondView.ok) { return; }
	assert firstView.value.eye == vec3(1.0, 0.0, 5.0);
	assert secondView.value.eye == vec3(-1.0, 1.0, 5.0);
	assert scene.activeCamera == camera;
}

test "a detached light lights nothing until it is attached again" {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const lamp: NodeId3D = oneLight(scene, vec3(1.0, 2.0, 3.0), {
		kind: LightKind.Point,
		color: vec3(1.0, 1.0, 1.0),
		radius: 9.0,
		power: 1.0,
		priority: 0,
	});
	let block: Vec<float32> = blockOf();
	const lit: Result<int32, LightError> = collectLights(scene, block);
	assert lit.ok && lit.value == 1;
	detach(scene, lamp);
	const dark: Result<int32, LightError> = collectLights(scene, block);
	assert dark.ok && dark.value == 0;
	attach(scene, scene.rootId(), lamp);
	const again: Result<int32, LightError> = collectLights(scene, block);
	assert again.ok && again.value == 1;
}

test "detach takes a subtree out of the drawn tree without freeing it, and attach brings it back" {
	const context: DrawContext = contextOf(1, 1);
	const scene: Scene3D = Scene3D.create(context);
	const group: NodeId3D = addGroup(
		scene, scene.rootId(), Transform3D.fromTranslation(vec3(10.0, 0.0, 0.0)),
	);
	const mesh: NodeId3D = oneMesh(scene, context, vec3(2.0, 0.0, 0.0), 0);
	attach(scene, group, mesh);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 1;
	detach(scene, group);
	assert scene.parents[group.index] == NO_NODE_3D;
	assert scene.isLive(group) && scene.isLive(mesh);
	assert refresh(scene, items) == 0;
	const gone: Result<Mat4, SceneError> = scene.worldOf(mesh);
	assert !gone.ok;
	if (!gone.ok) { assert gone.error == SceneError.DetachedNode; }
	assert context.meshPinned(context.meshAt(0)) == 1;
	detach(scene, group);
	attach(scene, scene.rootId(), group);
	assert refresh(scene, items) == 1;
	assert near(translationOf(items[0].world), 12.0, 0.0, 0.0);
}
