import { Vec3 } from "../../src/math/math3d";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { accepted } from "./accepted";

const DOWN_45_DEGREES: float32 = 0.785398;

function orthographicView(
	eye: Vec3, pitch: float32, farPlane: float32, worldPerTexel: float32,
	width: int32, height: int32,
): CameraView {
	const camera: Camera3D = {
		position: eye, yaw: 0.0, pitch: pitch, nearPlane: 0.1, farPlane: farPlane,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: worldPerTexel, snap: false,
		},
	};
	return accepted(camera.resolve(width, height), "the camera");
}

export function flatView(
	eye: Vec3, worldPerTexel: float32, width: int32, height: int32,
): CameraView {
	return orthographicView(eye, 0.0, 10.0, worldPerTexel, width, height);
}

export function tiltedView(
	eye: Vec3, worldPerTexel: float32, width: int32, height: int32,
): CameraView {
	return orthographicView(eye, DOWN_45_DEGREES, 20.0, worldPerTexel, width, height);
}

export function perspectiveView(
	eye: Vec3, farPlane: float32, width: int32, height: int32,
): CameraView {
	const camera: Camera3D = {
		position: eye, yaw: 0.0, pitch: 0.0, nearPlane: 0.5, farPlane: farPlane,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0471975512 },
	};
	return accepted(camera.resolve(width, height), "the camera");
}
