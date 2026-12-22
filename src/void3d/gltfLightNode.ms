// A glTF light as a scene light on a node of its own under the glTF node: it shines along that node's
// -Z, a scene light along its own +Z.

import { linearToSrgb, vec3 } from "../math/math3d";
import { GltfLight, GltfLightKind } from "./gltfLight";
import {
	LightInstance, LightKind, NodeId3D, Scene3D, Transform3D, addLightNode, setLightColor, setLightPower,
	setLightRadius, setLightShape,
} from "./scene";

const HALF_TURN_ABOUT_Y: Transform3D = {
	position: { x: 0.0, y: 0.0, z: 0.0 }, rotation: { x: 0.0, y: 1.0, z: 0.0, w: 0.0 },
	scale: { x: 1.0, y: 1.0, z: 1.0 },
};
// A light with no range ends where its brightest channel is this many lux, below one step of 8 bits.
const LEAST_LUX: float32 = 0.001;
const SHORTEST: float32 = 0.001;
// Half angles a scene spot takes (lightShape.ms validateSpot).
const NARROWEST: float32 = 0.002;
const WIDEST: float32 = 1.57;

function reachOf(light: Readonly<GltfLight>): float32 {
	if (light.range > 0.0) { return light.range; }
	const brightest: float64 = Math.max(light.color.x, light.color.y, light.color.z) * light.intensity;
	const reach: float32 = Math.sqrt(brightest / LEAST_LUX) as float32;
	return reach > SHORTEST ? reach : SHORTEST;
}

export function gltfLightInstance(light: Readonly<GltfLight>): LightInstance {
	const outer: float32 = Math.min(Math.max(light.outerCone, NARROWEST), WIDEST) as float32;
	return {
		kind: match (light.kind) {
			GltfLightKind.Directional => LightKind.Directional,
			GltfLightKind.Point => LightKind.Point,
			GltfLightKind.Spot => LightKind.Spot,
		},
		color: vec3(linearToSrgb(light.color.x), linearToSrgb(light.color.y), linearToSrgb(light.color.z)),
		radius: reachOf(light),
		inverseSquare: true,
		power: light.intensity,
		shape: { angle: 2.0 * outer, falloff: light.innerCone },
	};
}

export function addGltfLight(scene: Scene3D, under: NodeId3D, light: Readonly<GltfLight>): NodeId3D {
	return addLightNode(scene, under, HALF_TURN_ABOUT_Y, gltfLightInstance(light));
}

export function writeGltfLight(scene: Scene3D, node: NodeId3D, light: Readonly<GltfLight>): void {
	const made: LightInstance = gltfLightInstance(light);
	setLightColor(scene, node, made.color);
	setLightPower(scene, node, made.power);
	setLightRadius(scene, node, made.radius);
	setLightShape(scene, node, made.shape);
}
