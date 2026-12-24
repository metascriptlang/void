import { withDepth } from "../gpu/state";
import { vec3 } from "../math/math3d";
import { LowResView } from "../void3d/blit";
import { Camera3D, CameraView, ProjectionKind } from "../void3d/camera";
import { DrawItem } from "../void3d/draw";
import { Follow, FollowedPlace, defaults, followedPlace } from "../void3d/follower";
import { MeshData, Rgba, addBox } from "../void3d/meshData";
import {
	NodeId3D, Scene3D, Transform3D, addGroup, addMeshNode, refresh, remove, rootId, setLayers, setLocal,
	setVisible,
} from "../void3d/scene";
import { contextOf, materialAt, meshAt } from "./drawHelpers";

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const BLIT: LowResView = { width: 200, height: 100, scale: 1, offsetX: 0.0, offsetY: 0.0 };

function boxScene(): Scene3D {
	const context = contextOf(1, 1);
	let data: MeshData = MeshData.empty();
	if (!addBox(data, {
		base: vec3(0.0, -0.5, 0.0), size: vec3(1.0, 1.0, 1.0), yaw: 0.0, tilt: 0.0, color: WHITE,
	}).ok) { unreachable; }
	context.meshData[0] = data;
	return Scene3D.create(context);
}

function boxAt(scene: Scene3D, parent: NodeId3D, x: float32, z: float32): NodeId3D {
	const added = addMeshNode(scene, parent, Transform3D.fromTranslation(vec3(x, 0.0, z)),
		scene.context.meshAt(0), scene.context.materialAt(0));
	if (!added.ok) { unreachable; }
	return added.value;
}

// 10 pixels to a unit, the origin at the middle of the 200 by 100 frame.
function flatView(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 10.0), yaw: 0.0, pitch: 0.0, nearPlane: 1.0, farPlane: 21.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.1, snap: false },
	};
	const view = camera.resolve(200, 100);
	if (!view.ok) { unreachable; }
	return view.value;
}

function placed(scene: Scene3D, node: NodeId3D, follow: Follow): FollowedPlace {
	let items: Vec<DrawItem> = [];
	const _synced = refresh(scene, items);
	return scene.followedPlace(node, flatView(), BLIT, 1.0, 40.0, 10.0, follow);
}

function isAt(place: FollowedPlace, x: float32, y: float32): boolean {
	return Math.abs(place.x - x) < 0.01 && Math.abs(place.y - y) < 0.01;
}

test "a follower stands on the object, by the part of it the alignment names" {
	const scene = boxScene();
	const head = boxAt(scene, scene.rootId(), 3.0, 0.0);
	const corner = placed(scene, head, Follow.defaults());
	assert corner.shown && isAt(corner, 130.0, 50.0);
	const above = placed(scene, head,
		{ ...Follow.defaults(), offset: vec3(0.0, 1.0, 0.0), alignX: 0.5, alignY: 1.0 });
	assert isAt(above, 110.0, 30.0);
}

test "a place is in the units of a 2D scene presented at another scale, and its size is too" {
	const scene = boxScene();
	const head = boxAt(scene, scene.rootId(), 3.0, 0.0);
	const middle: Follow = { ...Follow.defaults(), alignX: 0.5, alignY: 1.0 };
	const _seen = placed(scene, head, middle);
	assert isAt(scene.followedPlace(head, flatView(), BLIT, 2.0, 40.0, 10.0, middle), 45.0, 15.0);
}

test "the point stands on a whole pixel, and the aligned node does unless told not to" {
	const scene = boxScene();
	const head = boxAt(scene, scene.rootId(), 3.04, 0.0);
	const middle: Follow = { ...Follow.defaults(), alignX: 0.5 };
	const _seen = placed(scene, head, middle);
	const odd = scene.followedPlace(head, flatView(), BLIT, 1.0, 41.0, 10.0, middle);
	assert isAt(odd, 110.0, 50.0);
	const loose = scene.followedPlace(
		head, flatView(), BLIT, 1.0, 41.0, 10.0, { ...middle, pixelSnap: false });
	assert isAt(loose, 109.5, 50.0);
}

test "it goes with an object past either plane, removed, or hidden when it follows that" {
	const scene = boxScene();
	const body = addGroup(scene, scene.rootId(), Transform3D.identity());
	const head = boxAt(scene, body, 0.0, 0.0);
	setVisible(scene, body, false);
	assert placed(scene, head, Follow.defaults()).shown;
	const following: Follow = { ...Follow.defaults(), followVisibility: true };
	assert !placed(scene, head, following).shown;
	setVisible(scene, body, true);
	assert placed(scene, head, following).shown;
	for (const z of [9.5, 12.0, -12.0]) {
		setLocal(scene, head, Transform3D.fromTranslation(vec3(0.0, 0.0, z as float32)));
		assert !placed(scene, head, Follow.defaults()).shown;
	}
	setLocal(scene, head, Transform3D.fromTranslation(vec3(0.0, 0.0, -12.0)));
	assert placed(scene, head, { ...Follow.defaults(), depthBias: 2.0 }).shown;
	const _count = remove(scene, head);
	assert !placed(scene, head, Follow.defaults()).shown;
}

test "a mesh in front hides it, and neither the object itself nor one behind does" {
	const scene = boxScene();
	const head = boxAt(scene, scene.rootId(), 0.0, 0.0);
	const _hat = boxAt(scene, head, 0.0, 2.0);
	const _behind = boxAt(scene, scene.rootId(), 0.0, -3.0);
	const cut: Follow = { ...Follow.defaults(), hideBehind: true };
	assert placed(scene, head, cut).shown;
	const wall = boxAt(scene, scene.rootId(), 0.0, 5.0);
	assert !placed(scene, head, cut).shown && placed(scene, head, Follow.defaults()).shown;
	assert placed(scene, head, { ...cut, depthBias: 6.0 }).shown;
	setVisible(scene, wall, false);
	assert placed(scene, head, cut).shown;
}

test "what writes no depth, or is not on the camera's layers, hides nothing" {
	const scene = boxScene();
	const head = boxAt(scene, scene.rootId(), 0.0, 0.0);
	const wall = boxAt(scene, scene.rootId(), 0.0, 5.0);
	const cut: Follow = { ...Follow.defaults(), hideBehind: true };
	assert !placed(scene, head, cut).shown;
	const solid = scene.context.materials[0].pass;
	scene.context.materials[0].pass = solid.withDepth(false, solid.depthTest);
	assert placed(scene, head, cut).shown;
	scene.context.materials[0].pass = solid;
	setLayers(scene, wall, 2);
	assert placed(scene, head, cut).shown;
}
