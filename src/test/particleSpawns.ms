// The spawns of a step for tests and benches that drive the block executor without a
// ParticleSystem: a point at `origin` heading in every direction, spawn k born firstAge - k *
// ageStep seconds before the step ends.

import { translation, vec3 } from "../math/math3d";
import { ParticleSystemAsset, ShapeType } from "../particles/asset";
import { shapeRows } from "../particles/shape";
import { SpawnRun, StepSpawns, emitterRows } from "../particles/spawnRun";
import { Vec3f, vec4f } from "../shader/std";

export function pointSpawns(origin: Vec3f, count: uint32, firstAge: float32, ageStep: float32): StepSpawns {
	const n: float32 = count as float32;
	const run: SpawnRun = {
		due: ageStep > 0.0 ?
			vec4f(firstAge / ageStep - (n - 1.0), 1.0 / ageStep, firstAge, 0.0) : vec4f(firstAge, 0.0, firstAge, 0.0),
		cycle: vec4f(n, 0.0, 1.0, 0.0),
		place: vec4f(0.0, n, 0.0, 0.0),
	};
	return {
		shape: shapeRows({ ...ParticleSystemAsset.defaults().shape, enabled: true, shapeType: ShapeType.Sphere, radius: 0.0 }),
		emitter: emitterRows(translation(origin.x, origin.y, origin.z), vec3(0.0, 0.0, 0.0), vec4f(0.0, 0.0, 0.0, 0.0)),
		runs: count > 0 ? [run] : [],
	};
}
