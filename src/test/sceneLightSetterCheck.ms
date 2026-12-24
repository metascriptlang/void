import { vec3, identityQuat } from "../math/math3d";
import {
	Scene3D, NodeId3D, LightKind, LightInstance, LightShape, LightError, addLightNode,
	collectLights, closeScene, setLightShape, setLightShadows,
} from "../void3d/scene";
import { SpotLightShape, angularWeight } from "../void3d/lightShape";
import { DrawContext } from "../void3d/draw";
import { NO_TEXTURE } from "../void3d/texture";
import { LIGHT_UNIFORM_LENGTH, LIGHT_RECORD_SHAPE, LIGHT_SPOT_CASTERS } from "../void3d/gpu3d";

const NO_SHAPE: LightShape = {
	angle: 0.0, verticalAngle: 0.0, falloff: 0.0, width: 0.0, height: 0.0, length: 0.0,
	capsuleRadius: 0.0,
};

function near(a: float32, b: float32): boolean {
	return Math.abs(a - b) <= 1e-5;
}

function spotOf(angle: float32, falloff: float32): LightInstance {
	return {
		kind: LightKind.Spot, color: vec3(1, 1, 1), radius: 9, power: 2, priority: 0,
		shape: { ...NO_SHAPE, angle: angle, falloff: falloff }, shadows: false, cookie: NO_TEXTURE,
	};
}

function placed(scene: Scene3D, light: LightInstance): NodeId3D {
	return addLightNode(scene, scene.rootId(),
		{ position: vec3(1, 2, 3), rotation: identityQuat(), scale: vec3(1, 1, 1) }, light);
}

function cone(values: Vec<float32>): Vec<float32> {
	const at: int32 = LIGHT_UNIFORM_LENGTH + LIGHT_RECORD_SHAPE + 4;
	return [values[at], values[at + 1]];
}

test "setLightShape moves a spot's cone at the next collect" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	defer closeScene(scene);
	const spot = placed(scene, spotOf(1.5707963268, 0.3490658504));
	let values: Vec<float32> = [];
	assert collectLights(scene, values).ok;
	assert near(cone(values)[0], 0.7071068) && near(cone(values)[1], 0.9396926);
	setLightShape(scene, spot, { ...NO_SHAPE, angle: 1.0471975512, falloff: 0.0 });
	assert collectLights(scene, values).ok;
	assert near(cone(values)[0], 0.8660254) && cone(values)[1] == 1.0;
	setLightShape(scene, spot, { ...NO_SHAPE, angle: 0.0 });
	const refused = collectLights(scene, values);
	assert !refused.ok && refused.error == LightError.BadLightShape;
}

test "a spot whose falloff reaches its half angle is a hard edge, a step at the outer cosine" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	defer closeScene(scene);
	const _spot = placed(scene, spotOf(1.5707963268, 0.7853981634));
	let values: Vec<float32> = [];
	assert collectLights(scene, values).ok;
	const outer: float32 = cone(values)[0];
	const inner: float32 = cone(values)[1];
	assert near(outer, 0.7071068) && inner > outer && inner - outer < 1e-7;
	const shape: SpotLightShape = {
		position: vec3(0, 0, 0), forward: vec3(0, 0, 1), range: 9.0,
		cone: { fullAngleRadians: 1.5707963268, falloffRadians: 0.7853981634 },
	};
	const inside = shape.angularWeight(vec3(0.99, 0.0, 1.0));
	const outside = shape.angularWeight(vec3(1.01, 0.0, 1.0));
	assert inside.ok && outside.ok;
	if (inside.ok && outside.ok) { assert inside.value == 1.0 && outside.value == 0.0; }
}

test "setLightShadows turns a spot's shadow on and off, and the block names every caster in order" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	defer closeScene(scene);
	const first = placed(scene, spotOf(1.0, 0.2));
	const second = placed(scene, spotOf(1.0, 0.2));
	let values: Vec<float32> = [];
	const named: int32 = LIGHT_SPOT_CASTERS;
	assert collectLights(scene, values).ok && values[named] == 0.0;
	setLightShadows(scene, second, true);
	assert collectLights(scene, values).ok && values[named] == 2.0 && values[named + 1] == 0.0;
	setLightShadows(scene, first, true);
	assert collectLights(scene, values).ok && values[named] == 1.0 && values[named + 1] == 2.0;
	setLightShadows(scene, second, false);
	assert collectLights(scene, values).ok && values[named] == 1.0 && values[named + 1] == 0.0;
}
