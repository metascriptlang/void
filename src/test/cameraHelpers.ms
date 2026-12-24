import { vec3 } from "../math/math3d";
import { Camera3D, CameraError, CameraView, ProjectionKind, resolve } from "../void3d/camera";

export function resolvedView(camera: Camera3D, width: int32, height: int32): CameraView {
	const result: Result<CameraView, CameraError> = camera.resolve(width, height);
	if (result.ok) { return result.value; }
	unreachable;
}

export function tiltedCamera(fovY: float32): Camera3D {
	return {
		position: vec3(1.0, 2.0, 3.0),
		yaw: 0.5,
		pitch: -0.25,
		orientation: null,
		nearPlane: 1.0,
		farPlane: 11.0,
		projection: { kind: ProjectionKind.Perspective, fovY: fovY },
	};
}
