import { vec3 } from "../math/math3d";
import { AnimationClock, AnimationError, Interpolation } from "../void3d/animation";
import {
	GltfCurve, GltfCurveMode, GltfCurvePath, GltfWeightCurve,
} from "../void3d/gltfCurve";
import { NodeId3D, Scene3D, Transform3D, addGroup, setName } from "../void3d/scene";

export function clockOf(
	frames: int32, sampling: float64, interpolation: Interpolation,
): AnimationClock {
	const made: Result<AnimationClock, AnimationError> =
		AnimationClock.forFrames(frames, sampling, interpolation);
	if (made.ok) { return made.value; }
	return {
		frameCount: 0,
		sampling: 0.0,
		speed: 0.0,
		frame: 0.0,
		loop: false,
		pause: true,
		interpolation: interpolation,
	};
}

export function close(actual: float32, expected: float32): boolean {
	return Math.abs(actual - expected) < 0.000002;
}

export function curve(path: GltfCurvePath, times: Vec<float32>, values: Vec<float32>): GltfCurve {
	const made = GltfCurve.forValues(path, GltfCurveMode.Linear, times, values);
	if (!made.ok) { unreachable; }
	return made.value;
}

export function weightCurve(
	count: int32, times: Vec<float32>, values: Vec<float32>,
): GltfWeightCurve {
	const made = GltfWeightCurve.forWeightValues(GltfCurveMode.Linear, count, times, values);
	if (!made.ok) { unreachable; }
	return made.value;
}

export function named(scene: Scene3D, parent: NodeId3D, name: string): NodeId3D {
	const added: NodeId3D = addGroup(scene, parent, Transform3D.identity());
	setName(scene, added, name);
	return added;
}

export function slide(x: float32): Transform3D {
	return Transform3D.fromTranslation(vec3(x, 0.0, 0.0));
}
