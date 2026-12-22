import { vec3 } from "../math/math3d";
import { DrawContext, DrawItem } from "../void3d/draw";
import { Material, Phase } from "../void3d/material";
import { Program } from "../void3d/gpu3d";
import { RenderState, BlendMode } from "../gpu/state";
import { PassList, sortBackToFront, sortByLayer } from "../void3d/passList";
import {
	Scene3D,
	NodeId3D,
	NO_NODE_ID,
	SceneError,
	Transform3D,
	addMeshNode,
	addCameraNode,
	setCulled,
	collectDrawListFor,
	refresh,
	remove,
	setRenderOrder,
	setLocal,
	syncWorld,
} from "../void3d/scene";
import { Bounds3D } from "../void3d/bounds";
import { keptWorld } from "../void3d/itemCull";
import { Camera3D, ProjectionKind } from "../void3d/camera";
import { collect, contextOf } from "./drawHelpers";

function meshAt(scene: Scene3D, context: DrawContext, mesh: int32, z: float32): NodeId3D {
	const added: Result<NodeId3D, SceneError> = addMeshNode(
		scene, scene.rootId(), Transform3D.fromTranslation(vec3(0.0, 0.0, z)),
		context.meshAt(mesh), context.materialAt(0),
	);
	return added.ok ? added.value : NO_NODE_ID;
}

function backToFront(): Vec<float32> {
	return [
		1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0,
		0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0,
	];
}

function alphaMaterials(): Vec<Material> {
	return [Material.plain(Program.Lit, RenderState.defaults(), Phase.Alpha)];
}

function alphaOrder(ref list: PassList, items: Vec<DrawItem>): int32 {
	collect(list, items, alphaMaterials());
	sortBackToFront(list, items, backToFront());
	return meshesInOrder(list, items);
}

function meshesInOrder(list: PassList, items: Vec<DrawItem>): int32 {
	let digits: int32 = 0;
	for (let i = 0; i < list.count; i++) {
		digits = digits * 10 + items[list.indices[i]].mesh.index;
	}
	return digits;
}

test "a node draws at order 0 until it is given one, and only that node changes" {
	const context: DrawContext = contextOf(2, 1);
	const scene: Scene3D = Scene3D.create(context);
	const a: NodeId3D = meshAt(scene, context, 0, 0.0);
	const b: NodeId3D = meshAt(scene, context, 1, 0.0);
	assert scene.renderOrderOf(a) == 0 && scene.renderOrderOf(b) == 0;
	assert scene.renderOrderOf(scene.rootId()) == 0;
	setRenderOrder(scene, a, -4);
	assert scene.renderOrderOf(a) == -4 && scene.renderOrderOf(b) == 0;
}

test "the draw list carries each node's order, and a literal that leaves it out draws at 0" {
	const context: DrawContext = contextOf(2, 1);
	const scene: Scene3D = Scene3D.create(context);
	const a: NodeId3D = meshAt(scene, context, 0, 0.0);
	const _b: NodeId3D = meshAt(scene, context, 1, 0.0);
	setRenderOrder(scene, a, 6);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 2;
	assert items[0].order == 6 && items[1].order == 0;
	const bare: DrawItem = { ...items[1], world: items[1].world };
	assert bare.order == 0;
}

test "an order written on a steady frame reaches the item in place, with no rebuild" {
	const context: DrawContext = contextOf(2, 1);
	const scene: Scene3D = Scene3D.create(context);
	const a: NodeId3D = meshAt(scene, context, 0, 0.0);
	const b: NodeId3D = meshAt(scene, context, 1, 0.0);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 2;
	assert !scene.structureChanged;
	setRenderOrder(scene, a, 3);
	setRenderOrder(scene, b, 2);
	assert !scene.structureChanged;
	assert refresh(scene, items) == 2;
	assert items[0].order == 3 && items[1].order == 2;
	assert items[0].mesh.index == 0 && items[1].mesh.index == 1;
	assert (items.length as int32) == 2;
}

test "a frame rewrites only the items a setter or a move reached" {
	const context: DrawContext = contextOf(2, 1);
	const scene: Scene3D = Scene3D.create(context);
	const a: NodeId3D = meshAt(scene, context, 0, 0.0);
	const _b: NodeId3D = meshAt(scene, context, 1, 0.0);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 2 && (scene.dirtySlots.length as int32) == 0;
	items[0].order = 9;
	assert refresh(scene, items) == 2 && items[0].order == 9;
	setRenderOrder(scene, a, 3);
	assert refresh(scene, items) == 2 && items[0].order == 3 && items[1].order == 0;
	items[1].order = 7;
	setLocal(scene, a, Transform3D.fromTranslation(vec3(0.0, 0.0, 4.0)));
	assert refresh(scene, items) == 2 && items[0].world.m43 == 4.0 && items[1].order == 7;
	assert (scene.dirtySlots.length as int32) == 0;
}

test "a node moved and given an order in one frame shows both, whichever came first" {
	const context: DrawContext = contextOf(2, 1);
	for (let m = 0; m < 2; m++) {
		context.meshData[m] = {
			...context.meshData[m], bounds: Bounds3D.fromValues(-1.0, -1.0, -1.0, 2.0, 2.0, 2.0),
		};
	}
	const scene: Scene3D = Scene3D.create(context);
	const a: NodeId3D = meshAt(scene, context, 0, 0.0);
	const b: NodeId3D = meshAt(scene, context, 1, 0.0);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 2;
	setLocal(scene, a, Transform3D.fromTranslation(vec3(0.0, 0.0, 4.0)));
	assert syncWorld(scene) == 1;
	setRenderOrder(scene, a, 3);
	setRenderOrder(scene, b, 5);
	setLocal(scene, b, Transform3D.fromTranslation(vec3(0.0, 0.0, 6.0)));
	assert refresh(scene, items) == 2;
	for (let i = 0; i < 2; i++) {
		const order: int32 = 3 + (i as int32) * 2;
		assert items[i].order == order && scene.itemCulls.rows[i].order == order;
		assert scene.itemCulls.bins[scene.itemCulls.rows[i].bin].order == order;
		assert items[i].world.m43 == (4 + i * 2) as float32;
		assert scene.itemCulls.spheres[i].z == items[i].world.m43;
	}
	setLocal(scene, a, Transform3D.fromTranslation(vec3(0.0, 0.0, 8.0)));
	assert refresh(scene, items) == 2 && items[0].world.m43 == 8.0 && items[0].order == 3;
	assert scene.itemCulls.keptWorld(0).m43 == 8.0 && scene.itemCulls.spheres[0].z == 8.0;
}

test "swapping two orders between frames swaps the draw order of an alpha list" {
	const context: DrawContext = contextOf(2, 1);
	const scene: Scene3D = Scene3D.create(context);
	const near: NodeId3D = meshAt(scene, context, 0, 0.9);
	const far: NodeId3D = meshAt(scene, context, 1, 0.1);
	let items: Vec<DrawItem> = [];
	let alpha: PassList = PassList.forPhase(Phase.Alpha);
	assert refresh(scene, items) == 2;
	assert alphaOrder(alpha, items) == 1;
	setRenderOrder(scene, near, 2);
	setRenderOrder(scene, far, 1);
	assert refresh(scene, items) == 2;
	assert alphaOrder(alpha, items) == 10;
	setRenderOrder(scene, near, 1);
	setRenderOrder(scene, far, 2);
	assert refresh(scene, items) == 2;
	assert alphaOrder(alpha, items) == 1;
	setRenderOrder(scene, near, 2);
	setRenderOrder(scene, far, 2);
	assert refresh(scene, items) == 2;
	assert alphaOrder(alpha, items) == 1;
	assert !scene.structureChanged;
}

test "an un-culled node comes back with its order" {
	const context: DrawContext = contextOf(2, 1);
	const scene: Scene3D = Scene3D.create(context);
	const a: NodeId3D = meshAt(scene, context, 0, 0.0);
	const _b: NodeId3D = meshAt(scene, context, 1, 0.0);
	setRenderOrder(scene, a, 9);
	let items: Vec<DrawItem> = [];
	setCulled(scene, a, true);
	assert refresh(scene, items) == 1;
	setCulled(scene, a, false);
	assert refresh(scene, items) == 2;
	assert items[0].order == 9 && items[1].order == 0;
}

test "a second camera's list carries the order, and a reused slot starts at 0" {
	const context: DrawContext = contextOf(2, 1);
	const scene: Scene3D = Scene3D.create(context);
	const a: NodeId3D = meshAt(scene, context, 0, 0.0);
	const request: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 10.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0 },
	};
	const camera: NodeId3D = addCameraNode(scene, null, Transform3D.identity(), request);
	setRenderOrder(scene, a, -2);
	let second: Vec<DrawItem> = [];
	assert collectDrawListFor(scene, camera, second) == 1;
	assert second[0].order == -2;
	assert remove(scene, a) == 1;
	const reused: NodeId3D = meshAt(scene, context, 1, 0.0);
	assert scene.renderOrderOf(reused) == 0;
}

test "equal orders keep node order in the layer sort" {
	const context: DrawContext = contextOf(4, 1);
	const scene: Scene3D = Scene3D.create(context);
	const a: NodeId3D = meshAt(scene, context, 0, 0.0);
	const b: NodeId3D = meshAt(scene, context, 1, 0.0);
	const c: NodeId3D = meshAt(scene, context, 2, 0.0);
	const d: NodeId3D = meshAt(scene, context, 3, 0.0);
	setRenderOrder(scene, a, 5);
	setRenderOrder(scene, b, 1);
	setRenderOrder(scene, c, 5);
	setRenderOrder(scene, d, 1);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 4;
	let opaque: PassList = PassList.forPhase(Phase.Alpha);
	collect(opaque, items, alphaMaterials());
	sortByLayer(opaque);
	assert meshesInOrder(opaque, items) == 1302;
}

function meshWith(scene: Scene3D, context: DrawContext, slot: int32, z: float32): NodeId3D {
	const added: Result<NodeId3D, SceneError> = addMeshNode(
		scene, scene.rootId(), Transform3D.fromTranslation(vec3(0.0, 0.0, z)),
		context.meshAt(slot), context.materialAt(slot),
	);
	return added.ok ? added.value : NO_NODE_ID;
}

test "an order interleaves only inside a phase; an opaque surface joins alpha by its phase" {
	const context: DrawContext = contextOf(3, 3);
	const scene: Scene3D = Scene3D.create(context);
	const blended: RenderState = RenderState.defaults().withBlendMode(BlendMode.Alpha);
	const materials: Vec<Material> = [
		Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque),
		Material.plain(Program.Lit, RenderState.defaults(), Phase.Alpha),
		Material.plain(Program.Lit, blended, Phase.Alpha),
	];
	const first: NodeId3D = meshWith(scene, context, 0, 0.5);
	const opaqueInAlpha: NodeId3D = meshWith(scene, context, 1, 0.5);
	const translucent: NodeId3D = meshWith(scene, context, 2, 0.5);
	setRenderOrder(scene, first, 9);
	setRenderOrder(scene, opaqueInAlpha, 2);
	setRenderOrder(scene, translucent, 1);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 3;
	let opaque: PassList = PassList.forPhase(Phase.Opaque);
	collect(opaque, items, materials);
	sortByLayer(opaque);
	assert meshesInOrder(opaque, items) == 0;
	let alpha: PassList = PassList.forPhase(Phase.Alpha);
	collect(alpha, items, materials);
	sortBackToFront(alpha, items, backToFront());
	assert meshesInOrder(alpha, items) == 21;
	setRenderOrder(scene, opaqueInAlpha, 0);
	assert refresh(scene, items) == 3;
	collect(alpha, items, materials);
	sortBackToFront(alpha, items, backToFront());
	assert meshesInOrder(alpha, items) == 12;
}
