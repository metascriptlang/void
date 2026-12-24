import { Vec3 } from "../../math/math3d";
import { TextureId } from "../texture";
import { NodeKind, Transform3D, NodeId3D } from "./node";
import { LightShape, LightInstance } from "./tables";
import { Scene3D, payloadRow, stopOnClosed } from "./state";
import { newSlot, parentRow, linkChild } from "./tree";

// h3d.scene.Light: an object whose payload is a light rather than a drawable. Named with the
// Node suffix for the same reason as `addMeshNode` (the compiler card above).
export function addLightNode(
	scene: Scene3D,
	parent: NodeId3D | null,
	local: Transform3D,
	light: LightInstance,
): NodeId3D {
	const under: int32 = parentRow(scene, parent, "addLightNode");
	const payload: int32 = scene.lights.length as int32;
	scene.lights.push(light);
	const id: NodeId3D = newSlot(scene, NodeKind.Light, under, payload, local);
	scene.lightOwners.push(id.index);
	linkChild(scene, under, id.index);
	return id;
}

// The flicker path: power moves every few frames, and `collectLights` re-reads it, so nothing
// else needs to hear about the change.
export function setLightPower(scene: Scene3D, id: NodeId3D, power: float32): void {
	scene.lights[scene.payloadRow(id, NodeKind.Light, "setLightPower")].power = power;
}

export function setLightColor(scene: Scene3D, id: NodeId3D, color: Vec3): void {
	scene.lights[scene.payloadRow(id, NodeKind.Light, "setLightColor")].color = color;
}

export function setLightRadius(scene: Scene3D, id: NodeId3D, radius: float32): void {
	scene.lights[scene.payloadRow(id, NodeKind.Light, "setLightRadius")].radius = radius;
}

export function setLightPriority(scene: Scene3D, id: NodeId3D, priority: int32): void {
	scene.lights[scene.payloadRow(id, NodeKind.Light, "setLightPriority")].priority = priority;
}

// SpotLight's angle and fallOff setters, RectangleLight's and CapsuleLight's sizes: read at the
// next collectLights, which refuses a shape out of range as it does one addLightNode was given.
export function setLightShape(scene: Scene3D, id: NodeId3D, shape: LightShape): void {
	scene.lights[scene.payloadRow(id, NodeKind.Light, "setLightShape")].shape = shape;
}

// shadows.enabled's setter; collectLights refuses a map more casters than SHADOW_CASTERS_MAX.
export function setLightShadows(scene: Scene3D, id: NodeId3D, shadows: boolean): void {
	scene.lights[scene.payloadRow(id, NodeKind.Light, "setLightShadows")].shadows = shadows;
}

// SpotLight.cookie's setter; NO_TEXTURE takes it off.
export function setLightCookie(scene: Scene3D, id: NodeId3D, cookie: TextureId): void {
	scene.lights[scene.payloadRow(id, NodeKind.Light, "setLightCookie")].cookie = cookie;
}

export function setAmbient(scene: Scene3D, ambient: Vec3): void {
	if (scene.closed) { stopOnClosed("setAmbient"); }
	scene.ambientLight = ambient;
}
