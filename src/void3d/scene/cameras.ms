import { Camera3D, CameraError, rotationOfBasis } from "../camera";
import { DEFAULT_LAYERS } from "../layers";
import { NO_NODE_3D, NodeKind, Transform3D, NodeId3D } from "./node";
import { Scene3D, isLive, liveRow, requireOpen } from "./state";
import { markStructureChanged } from "./changes";
import { newSlot, parentRow, linkChild, connectedRow } from "./tree";
import { syncWorld } from "./world";

export function addCameraNode(
	scene: Scene3D,
	parent: NodeId3D | null,
	local: Transform3D,
	camera: Camera3D,
): NodeId3D {
	const under: int32 = parentRow(scene, parent, "addCameraNode");
	const id: NodeId3D = newSlot(scene, NodeKind.Group, under, NO_NODE_3D, local);
	scene.cameras.push({ node: id, camera: camera, layers: DEFAULT_LAYERS });
	linkChild(scene, under, id.index);
	return id;
}

// A camera node posed by the camera's own position, yaw and pitch (or its orientation), under
// `parent`: the pose is written once, into the node, and `cameraViewOf` reads it from there.
// The position is the node's local one, so under a moved parent it is parent-local, not world.
// Bevy's `Camera3d` beside a `Transform` is two components the caller keeps in step; here the
// constructor does it. A later `setLocal` on the node moves the camera and leaves the binding's
// yaw, pitch and position stale: read the pose through `cameraViewOf`, never from the binding.
export function addCameraAt(
	scene: Scene3D,
	parent: NodeId3D | null,
	camera: Camera3D,
): NodeId3D {
	const pose: Transform3D = {
		...Transform3D.identity(),
		position: camera.position,
		rotation: rotationOfBasis(camera.basisOf()),
	};
	return addCameraNode(scene, parent, pose, camera);
}

function cameraRow(scene: Scene3D, id: NodeId3D, call: string): int32 {
	const _live: int32 = scene.liveRow(id, call);
	for (let i = 0; i < (scene.cameras.length as int32); i++) {
		if (scene.cameras[i].node == id) { return i; }
	}
	return stopOnUnboundCamera(id, call);
}

function stopOnUnboundCamera(id: NodeId3D, call: string): int32 {
	console.log(`void3d: ${call} on node ${id.index} without a camera binding`);
	unreachable;
}

export function setCameraOf(scene: Scene3D, id: NodeId3D, camera: Camera3D): void {
	const row: int32 = cameraRow(scene, id, "setCameraOf");
	scene.cameras[row].camera = camera;
}

export function setActiveCamera(scene: Scene3D, id: NodeId3D | null): void {
	scene.requireOpen("setActiveCamera");
	if (id !== null) {
		const _camera: int32 = cameraRow(scene, id, "setActiveCamera");
	}
	const active: NodeId3D | null = scene.activeCamera;
	if (id === null ? active === null : active !== null && active.index == id.index &&
		active.generation == id.generation) {
		return;
	}
	scene.activeCamera = id;
	markStructureChanged(scene);
}

export function cameraOf(scene: Scene3D, fallback: Camera3D): Result<Camera3D, CameraError> {
	scene.requireOpen("cameraOf");
	const active: NodeId3D | null = scene.activeCamera;
	if (active === null) { return Result.ok(fallback); }
	return cameraViewOf(scene, active);
}

export function cameraViewOf(scene: Scene3D, id: NodeId3D): Result<Camera3D, CameraError> {
	scene.requireOpen("cameraViewOf");
	if (!scene.isLive(id)) { return Result.err(CameraError.StaleCameraNode); }
	if (!connectedRow(scene, id.index)) { return Result.err(CameraError.DetachedCameraNode); }
	const _synced: int32 = syncWorld(scene);
	const row: int32 = cameraRow(scene, id, "cameraViewOf");
	return Camera3D.fromWorld(scene.worlds[id.index], scene.cameras[row].camera);
}

export function setCameraLayers(scene: Scene3D, id: NodeId3D, layers: uint32): void {
	const row: int32 = cameraRow(scene, id, "setCameraLayers");
	scene.cameras[row].layers = layers;
	markStructureChanged(scene);
}

export function cameraLayersOf(scene: Scene3D, id: NodeId3D): uint32 {
	return scene.cameras[cameraRow(scene, id, "cameraLayersOf")].layers;
}

export function activeLayers(scene: Scene3D): uint32 {
	const active: NodeId3D | null = scene.activeCamera;
	if (active === null || !scene.isLive(active)) { return DEFAULT_LAYERS; }
	return scene.cameras[cameraRow(scene, active, "collectDrawList")].layers;
}

export function forgetCamera(scene: Scene3D, index: int32): void {
	for (let i = 0; i < (scene.cameras.length as int32); i++) {
		if (scene.cameras[i].node.index != index) { continue; }
		scene.cameras[i] = scene.cameras[(scene.cameras.length as int32) - 1];
		scene.cameras.pop();
		return;
	}
}
