import { Vec3, vec3, quatBetween } from "../../math/math3d";
import {
	NodeId3D,
	Transform3D,
	LightKind,
	addLightNode,
	setLocal,
	setLightPower,
	setAmbient,
	NO_NODE_ID,
} from "../../void3d/scene";
import { tree } from "./stage";
import { nextRandom } from "./random";

export const FLICKER_FRAMES: int32 = 4;
const FIRE_HEIGHT: float32 = 0.55;
const FIRE_INTENSITY: float32 = 1.35;
const FIRE_RADIUS: float32 = 9.0;

let fireLight: NodeId3D = NO_NODE_ID;

// The moon as h3d.scene.fwd.DirLight: its direction is the node's front vector, and the
// shader wants the vector at the light, so the node faces away from it. Priority 100, the
// value Heaps' DirLight sorts at.
function addMoon(root: NodeId3D): void {
	const moonToward: Vec3 = vec3(0.35, 0.9, 0.25).normalized();
	const _moon = addLightNode(
		tree,
		root,
		{
			...Transform3D.identity(),
			rotation: quatBetween(vec3(0.0, 0.0, 1.0), moonToward.scaled(-1.0)),
		},
		{
			kind: LightKind.Directional,
			color: vec3(1.0, 1.0, 1.0),
			radius: 0.0,
			power: 0.22,
			priority: 100,
		},
	);
}

// The fire as h3d.scene.fwd.PointLight: its position is the node's world translation, and
// `flicker` moves both that and its power.
function addFire(root: NodeId3D): void {
	fireLight = addLightNode(
		tree,
		root,
		Transform3D.fromTranslation(vec3(0.0, FIRE_HEIGHT, 0.0)),
		{
			kind: LightKind.Point,
			color: vec3(1.0, 0.45, 0.16),
			radius: FIRE_RADIUS,
			power: FIRE_INTENSITY,
			priority: 0,
		},
	);
}

export function addLights(root: NodeId3D): void {
	setAmbient(tree, vec3(0.33, 0.36, 0.6));
	addMoon(root);
	addFire(root);
}

export function flicker(frame: int32): void {
	if (frame % FLICKER_FRAMES != 0) { return; }
	const offsetX: float32 = (nextRandom() - 0.5) * 0.16;
	const offsetY: float32 = (nextRandom() - 0.5) * 0.12;
	const offsetZ: float32 = (nextRandom() - 0.5) * 0.16;
	const strength: float32 = 1.0 + (nextRandom() - 0.5) * 0.14;
	setLocal(
		tree,
		fireLight,
		Transform3D.fromTranslation(vec3(offsetX, FIRE_HEIGHT + offsetY, offsetZ)),
	);
	setLightPower(tree, fireLight, FIRE_INTENSITY * strength);
}
