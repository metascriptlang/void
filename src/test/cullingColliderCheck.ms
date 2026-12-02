import { Mat4, identity, translation, vec3, quatOfRotation, rotationY } from "../math/math3d";
import { Bounds3D } from "../void3d/bounds";
import { Sphere3D } from "../void3d/sphere";
import { OrientedBounds3D } from "../void3d/orientedBounds";
import { CullingCollider, ColliderShape, Frustum3D } from "../void3d/frustum";
import { DrawContext, DrawItem, GpuMesh, MeshId, addMaterial } from "../void3d/draw";
import { Material, Phase, ShadowCasting } from "../void3d/material";
import { RenderState } from "../gpu/state";
import { Program } from "../void3d/gpu3d";
import { RENDERER_UNIFORM_LENGTH } from "../void3d/renderer";
import {
	Scene3D, NodeId3D, Transform3D, addGroup, addMeshNode, refresh, setLocal, setInheritCulled,
	setCullingCollider, cullingColliderOf,
} from "../void3d/scene";
import {
	PassList, collectVisible, collectVisibleCulled, collectCasters, filterFrustumInto,
} from "../void3d/passList";
import { added, litShape, meshAt, materialAt } from "./drawHelpers";
when (voidDummy) {
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
}

// The camera sees the clip box x, y in [-1, 1], z in [0, 1]; a light sees the same box moved 10
// along x, so a point at x = 10 is in the light's frustum and out of the camera's.
function cameraView(): Frustum3D {
	return Frustum3D.fromMatrix(identity());
}

function lightView(): Frustum3D {
	return Frustum3D.fromMatrix(translation(-10.0, 0.0, 0.0));
}

function boxContext(): DrawContext {
	const context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const mesh: MeshId = added(context, litShape());
	context.meshData[mesh.index] = {
		...context.meshData[mesh.index],
		bounds: Bounds3D.fromValues(-0.3, -0.25, -0.1, 0.6, 0.5, 0.2),
	};
	const _opaque = addMaterial(
		context, Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque),
	);
	return context;
}

function at(x: float32): Transform3D {
	return { ...Transform3D.identity(), position: vec3(x, 0.0, 0.5) };
}

function meshAtX(scene: Scene3D, parent: NodeId3D, x: float32): NodeId3D {
	const node = addMeshNode(scene, parent, at(x), scene.context.meshAt(0),
		scene.context.materialAt(0));
	if (!node.ok) { unreachable; }
	return node.value;
}

function ball(x: float32): CullingCollider {
	return {
		shape: ColliderShape.Sphere, sphere: { center: vec3(x, 0.0, 0.5), radius: 0.2 },
	};
}

function phaseLists(): Vec<PassList> {
	return [
		PassList.forPhase(Phase.Opaque), PassList.forPhase(Phase.Alpha),
		PassList.forPhase(Phase.Additive), PassList.forPhase(Phase.Decal),
		PassList.forPhase(Phase.DecalAfterToneMap), PassList.forPhase(Phase.BeforeToneMap),
		PassList.forPhase(Phase.AfterToneMap), PassList.forPhase(Phase.Overlay),
	];
}

// How many of the scene's items the camera keeps, by the per-item walk.
function seen(scene: Scene3D, ref items: Vec<DrawItem>, frustum: Frustum3D): int32 {
	const _count = refresh(scene, items);
	let opaque = PassList.forPhase(Phase.Opaque);
	let alpha = PassList.forPhase(Phase.Alpha);
	let additive = PassList.forPhase(Phase.Additive);
	let decal = PassList.forPhase(Phase.Decal);
	let late = PassList.forPhase(Phase.DecalAfterToneMap);
	let before = PassList.forPhase(Phase.BeforeToneMap);
	let after = PassList.forPhase(Phase.AfterToneMap);
	let overlay = PassList.forPhase(Phase.Overlay);
	const excluded = collectVisible(opaque, alpha, additive, decal, late, before, after, overlay,
		items,
		scene.context.materials, scene.context.meshData, frustum);
	return (items.length as int32) - excluded;
}

test "a node's own collider culls its item in place of the mesh bounds" {
	const scene = Scene3D.create(boxContext());
	const node = meshAtX(scene, scene.rootId(), 0.0);
	let items: Vec<DrawItem> = [];
	assert seen(scene, items, cameraView()) == 1;
	setCullingCollider(scene, node, ball(5.0));
	assert seen(scene, items, cameraView()) == 0;
	setCullingCollider(scene, node, ball(0.0));
	assert seen(scene, items, cameraView()) == 1;
	setLocal(scene, node, at(5.0));
	assert seen(scene, items, cameraView()) == 1;
}

test "box and oriented box colliders cull as their shapes do" {
	const scene = Scene3D.create(boxContext());
	const node = meshAtX(scene, scene.rootId(), 0.0);
	let items: Vec<DrawItem> = [];
	const far: CullingCollider = {
		shape: ColliderShape.Box, box: Bounds3D.fromValues(4.0, -0.1, 0.4, 0.2, 0.2, 0.2),
	};
	const near: CullingCollider = {
		shape: ColliderShape.Box, box: Bounds3D.fromValues(0.9, -0.1, 0.4, 0.2, 0.2, 0.2),
	};
	setCullingCollider(scene, node, far);
	assert seen(scene, items, cameraView()) == 0;
	setCullingCollider(scene, node, near);
	assert seen(scene, items, cameraView()) == 1;
	const turned = OrientedBounds3D.fromMatrix(
		translation(3.0, 0.0, 0.5) * rotationY(0.7));
	assert turned.ok;
	setCullingCollider(scene, node, {
		shape: ColliderShape.OrientedBox,
		oriented: { ...turned.value, halfSize: vec3(0.2, 0.2, 0.2) },
	});
	assert seen(scene, items, cameraView()) == 0;
}

test "a child inherits its parent's collider only under inheritCulled" {
	const scene = Scene3D.create(boxContext());
	const group = addGroup(scene, scene.rootId(), Transform3D.identity());
	const child = meshAtX(scene, group, 0.0);
	let items: Vec<DrawItem> = [];
	setCullingCollider(scene, group, ball(5.0));
	assert seen(scene, items, cameraView()) == 1;
	setInheritCulled(scene, group, true);
	assert seen(scene, items, cameraView()) == 0;
	assert cullingColliderOf(scene, child) === null;
	setInheritCulled(scene, group, false);
	assert seen(scene, items, cameraView()) == 1;
}

test "inheritance passes the nearest collider through groups that have none" {
	const scene = Scene3D.create(boxContext());
	const top = addGroup(scene, scene.rootId(), Transform3D.identity());
	const middle = addGroup(scene, top, Transform3D.identity());
	const _leaf = meshAtX(scene, middle, 0.0);
	let items: Vec<DrawItem> = [];
	setInheritCulled(scene, top, true);
	setInheritCulled(scene, middle, true);
	setCullingCollider(scene, top, ball(5.0));
	assert seen(scene, items, cameraView()) == 0;
	setCullingCollider(scene, middle, ball(0.0));
	assert seen(scene, items, cameraView()) == 1;
	setCullingCollider(scene, middle, null);
	assert seen(scene, items, cameraView()) == 0;
}

test "a child's own collider wins over the inherited one" {
	const scene = Scene3D.create(boxContext());
	const group = addGroup(scene, scene.rootId(), Transform3D.identity());
	setInheritCulled(scene, group, true);
	setCullingCollider(scene, group, ball(5.0));
	const plain = meshAtX(scene, group, 0.0);
	const own = meshAtX(scene, group, 0.1);
	setCullingCollider(scene, own, ball(0.0));
	let items: Vec<DrawItem> = [];
	assert seen(scene, items, cameraView()) == 1;
	assert cullingColliderOf(scene, plain) === null;
	setCullingCollider(scene, own, ball(7.0));
	assert seen(scene, items, cameraView()) == 0;
}

test "clearing a collider restores culling by the mesh bounds" {
	const scene = Scene3D.create(boxContext());
	const inside = meshAtX(scene, scene.rootId(), 0.0);
	const outside = meshAtX(scene, scene.rootId(), 5.0);
	let items: Vec<DrawItem> = [];
	assert seen(scene, items, cameraView()) == 1;
	setCullingCollider(scene, inside, ball(5.0));
	setCullingCollider(scene, outside, ball(0.0));
	assert seen(scene, items, cameraView()) == 1;
	assert items[0].collider !== null && items[1].collider !== null;
	setCullingCollider(scene, inside, null);
	setCullingCollider(scene, outside, null);
	assert seen(scene, items, cameraView()) == 1;
	assert items[0].collider === null && items[1].collider === null;
	assert cullingColliderOf(scene, inside) === null;
}

test "shadow casters are culled by the collider against each light frustum" {
	const scene = Scene3D.create(boxContext());
	const byCamera = meshAtX(scene, scene.rootId(), 0.0);
	const byLight = meshAtX(scene, scene.rootId(), 0.1);
	const _bare = meshAtX(scene, scene.rootId(), 0.2);
	setCullingCollider(scene, byCamera, ball(0.0));
	setCullingCollider(scene, byLight, ball(10.0));
	let items: Vec<DrawItem> = [];
	scene.context.materials[0] = { ...scene.context.materials[0], castShadows: ShadowCasting.On };
	const _count = refresh(scene, items);
	let casters = PassList.forPhase(Phase.Opaque);
	collectCasters(casters, items, scene.context.materials);
	assert casters.count == 3;
	let inCamera = PassList.forPhase(Phase.Opaque);
	let inLight = PassList.forPhase(Phase.Opaque);
	const meshes = scene.context.meshData;
	const outOfCamera = filterFrustumInto(inCamera, casters, items, meshes, cameraView());
	const outOfLight = filterFrustumInto(inLight, casters, items, meshes, lightView());
	assert outOfCamera == 1 && inCamera.count == 2;
	assert inCamera.indices[0] == 0 && inCamera.indices[1] == 2;
	assert outOfLight == 2 && inLight.count == 1 && inLight.indices[0] == 1;
}

function agreed(scene: Scene3D, items: Vec<DrawItem>, frustum: Frustum3D): int32 {
	const context: DrawContext = scene.context;
	let a0 = PassList.forPhase(Phase.Opaque);
	let a1 = PassList.forPhase(Phase.Alpha);
	let a2 = PassList.forPhase(Phase.Additive);
	let a3 = PassList.forPhase(Phase.Decal);
	let a4 = PassList.forPhase(Phase.DecalAfterToneMap);
	let a5 = PassList.forPhase(Phase.BeforeToneMap);
	let a6 = PassList.forPhase(Phase.AfterToneMap);
	let a7 = PassList.forPhase(Phase.Overlay);
	let b0 = PassList.forPhase(Phase.Opaque);
	let b1 = PassList.forPhase(Phase.Alpha);
	let b2 = PassList.forPhase(Phase.Additive);
	let b3 = PassList.forPhase(Phase.Decal);
	let b4 = PassList.forPhase(Phase.DecalAfterToneMap);
	let b5 = PassList.forPhase(Phase.BeforeToneMap);
	let b6 = PassList.forPhase(Phase.AfterToneMap);
	let b7 = PassList.forPhase(Phase.Overlay);
	let trusted: Vec<boolean> = [];
	const expected: int32 = collectVisible(a0, a1, a2, a3, a4, a5, a6, a7, items, context.materials,
		context.meshData, frustum);
	const got: int32 = collectVisibleCulled(b0, b1, b2, b3, b4, b5, b6, b7, items, context.materials,
		context.meshData, frustum, scene.itemCulls, trusted);
	if (got != expected || a0.count != b0.count) { return -1; }
	for (let i = 0; i < a0.count; i++) {
		if (a0.indices[i] != b0.indices[i]) { return -1; }
	}
	return got;
}

test "the batched walk keeps what the per-item walk keeps with colliders present" {
	const scene = Scene3D.create(boxContext());
	const wrapped = addGroup(scene, scene.rootId(), Transform3D.identity());
	setInheritCulled(scene, wrapped, true);
	let nodes: Vec<NodeId3D> = [];
	for (let k = 0; k < 90; k++) {
		const x: float32 = ((k % 30) as float32 - 15.0) * 0.2;
		const parent: NodeId3D = k % 3 == 0 ? wrapped : scene.rootId();
		nodes.push(meshAtX(scene, parent, x));
	}
	let items: Vec<DrawItem> = [];
	const _first = refresh(scene, items);
	const frustum: Frustum3D = cameraView();
	const bare: int32 = agreed(scene, items, frustum);
	assert bare > 0;
	setCullingCollider(scene, wrapped, ball(6.0));
	for (let k = 0; k < 90; k++) {
		const x: float32 = ((k % 30) as float32 - 15.0) * 0.2;
		if (k % 3 == 1) { setCullingCollider(scene, nodes[k], ball(x * 0.5)); }
		if (k % 6 == 2) {
			setCullingCollider(scene, nodes[k], {
				shape: ColliderShape.Box, box: Bounds3D.fromValues(x, -0.1, 0.4, 0.3, 0.2, 0.2),
			});
		}
	}
	const _second = refresh(scene, items);
	const withColliders: int32 = agreed(scene, items, frustum);
	assert withColliders >= 0 && withColliders != bare;
	assert agreed(scene, items, frustum) == withColliders;
	assert agreed(scene, items, lightView()) >= 0;
	setLocal(scene, nodes[4], at(30.0));
	setCullingCollider(scene, nodes[4], null);
	const _third = refresh(scene, items);
	assert agreed(scene, items, frustum) >= 0;
}
