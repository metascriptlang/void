import { Quat, Vec3, quatBetween, vec3 } from "../../src/math/math3d";
import { LightKind, NodeId3D, Scene3D, Transform3D, addLightNode } from "../../src/void3d/scene";

export function addSun(scene: Scene3D, rotation: Quat, power: float32): NodeId3D {
	return addLightNode(scene, scene.rootId(), { ...Transform3D.identity(), rotation: rotation }, {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0), radius: 0.0, power: power,
		priority: 0,
	});
}

export function addSunToward(scene: Scene3D, direction: Vec3, power: float32): NodeId3D {
	return addSun(scene, quatBetween(vec3(0.0, 0.0, 1.0), direction), power);
}
