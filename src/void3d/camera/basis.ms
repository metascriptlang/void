import { EPSILON, Mat4, Quat, Vec3, normalized, quatOfRotation, vec3 } from "../../math/math3d";
import { Camera3D, CameraBasis, CameraError } from "./view";

function sine(a: float32): float32 { return Math.sin(a) as float32; }
function cosine(a: float32): float32 { return Math.cos(a) as float32; }

function finiteWorld(world: Mat4): boolean {
	return Number.isFinite(world.m11) && Number.isFinite(world.m12) &&
		Number.isFinite(world.m13) && Number.isFinite(world.m14) &&
		Number.isFinite(world.m21) && Number.isFinite(world.m22) &&
		Number.isFinite(world.m23) && Number.isFinite(world.m24) &&
		Number.isFinite(world.m31) && Number.isFinite(world.m32) &&
		Number.isFinite(world.m33) && Number.isFinite(world.m34) &&
		Number.isFinite(world.m41) && Number.isFinite(world.m42) &&
		Number.isFinite(world.m43) && Number.isFinite(world.m44);
}

function boundedAxis(axis: Vec3): Vec3 {
	const largest: float32 =
		Math.max(Math.abs(axis.x), Math.max(Math.abs(axis.y), Math.abs(axis.z))) as float32;
	if (largest == 0.0) { return vec3(0.0, 0.0, 0.0); }
	return vec3(axis.x / largest, axis.y / largest, axis.z / largest);
}

function preciseCross(up: Vec3, back: Vec3): Vec3 {
	const ux: float64 = up.x as float64;
	const uy: float64 = up.y as float64;
	const uz: float64 = up.z as float64;
	const bx: float64 = back.x as float64;
	const by: float64 = back.y as float64;
	const bz: float64 = back.z as float64;
	return vec3(
		(uy * bz - uz * by) as float32,
		(uz * bx - ux * bz) as float32,
		(ux * by - uy * bx) as float32,
	);
}

export function fromWorld(
	this typeof Camera3D,
	world: Mat4,
	request: Camera3D,
): Result<Camera3D, CameraError> {
	if (!finiteWorld(world)) { return Result.err(CameraError.NonFinitePose); }
	if (world.m14 != 0.0 || world.m24 != 0.0 || world.m34 != 0.0 || world.m44 != 1.0) {
		return Result.err(CameraError.BadWorldPose);
	}
	const boundedBack: Vec3 = boundedAxis(vec3(world.m31, world.m32, world.m33));
	const wantedUp: Vec3 = boundedAxis(vec3(world.m21, world.m22, world.m23));
	const across: Vec3 = preciseCross(wantedUp, boundedBack);
	const axesSquared: float32 = wantedUp.lengthSquared() * boundedBack.lengthSquared();
	if (across.lengthSquared() <= EPSILON * axesSquared) {
		return Result.err(CameraError.BadWorldPose);
	}
	const back: Vec3 = boundedBack.normalized();
	const right: Vec3 = across.normalized();
	const basis: CameraBasis = {
		right: right, up: back.cross(right), forward: back.scaled(-1.0),
	};
	return Result.ok({
		...request, position: vec3(world.m41, world.m42, world.m43),
		yaw: 0.0, pitch: 0.0, orientation: basis,
	});
}

export function validOrientation(basis: CameraBasis): boolean {
	return basis.right.finitePoint() && basis.up.finitePoint() && basis.forward.finitePoint() &&
		Math.abs(basis.right.lengthSquared() - 1.0) <= 1e-4 &&
		Math.abs(basis.up.lengthSquared() - 1.0) <= 1e-4 &&
		Math.abs(basis.forward.lengthSquared() - 1.0) <= 1e-4 &&
		Math.abs(basis.right.dot(basis.up)) <= 1e-4 &&
		Math.abs(basis.right.dot(basis.forward)) <= 1e-4 &&
		Math.abs(basis.up.dot(basis.forward)) <= 1e-4 &&
		basis.right.cross(basis.up).dot(basis.forward) < -0.9999;
}

export function basisOf(this camera: Camera3D): CameraBasis {
	const orientation: CameraBasis | null = camera.orientation;
	if (orientation !== null) { return orientation; }
	const yawSin: float32 = sine(camera.yaw);
	const yawCos: float32 = cosine(camera.yaw);
	const pitchSin: float32 = sine(camera.pitch);
	const pitchCos: float32 = cosine(camera.pitch);
	return {
		right: vec3(yawCos, 0.0, -yawSin),
		up: vec3(-yawSin * pitchSin, pitchCos, -yawCos * pitchSin),
		forward: vec3(-yawSin * pitchCos, -pitchSin, -yawCos * pitchCos),
	};
}

// The rotation that turns a node's x, y and z to the basis's right, up and back: a camera node's
// own rotation (scene.ms addCameraAt), and a label that faces the camera (worldLabel.ms).
export function rotationOfBasis(basis: CameraBasis): Quat {
	return quatOfRotation({
		m11: basis.right.x, m12: basis.right.y, m13: basis.right.z, m14: 0.0,
		m21: basis.up.x, m22: basis.up.y, m23: basis.up.z, m24: 0.0,
		m31: -basis.forward.x, m32: -basis.forward.y, m33: -basis.forward.z, m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 1.0,
	});
}

// h3d.Camera.makeCameraMatrix's axes, right-handed: back points from the target to the eye and
// right is up x back. When up is parallel to back, Heaps' fallback (back.y, back.z, back.x) is the
// right axis, made perpendicular to back so the basis stays orthonormal for any up.
export function lookAtBasis(eye: Vec3, target: Vec3, up: Vec3): CameraBasis {
	const back: Vec3 = (eye - target).normalized();
	let right: Vec3 = up.cross(back).normalized();
	if (right.lengthSquared() == 0.0) {
		const fallback: Vec3 = vec3(back.y, back.z, back.x);
		right = (fallback - back.scaled(fallback.dot(back))).normalized();
	}
	return { right: right, up: back.cross(right), forward: back.scaled(-1.0) };
}

// The rotation that turns a node's +Z toward the target: a light's front (scene.ms) and any node,
// as three.js Object3D.lookAt aims a non-camera object. A camera takes lookAtBasis instead.
export function lookAtRotation(position: Vec3, target: Vec3, up: Vec3): Quat {
	return rotationOfBasis(lookAtBasis(target, position, up));
}

// h3d.Camera.makeCameraMatrix: the transpose of a lookAt, so that `p * m` reads `p - eye` in the
// camera's own axes.
export function makeCameraMatrix(this basis: CameraBasis, eye: Vec3): Mat4 {
	return {
		m11: basis.right.x, m12: basis.up.x, m13: basis.forward.x, m14: 0.0,
		m21: basis.right.y, m22: basis.up.y, m23: basis.forward.y, m24: 0.0,
		m31: basis.right.z, m32: basis.up.z, m33: basis.forward.z, m34: 0.0,
		m41: -basis.right.dot(eye),
		m42: -basis.up.dot(eye),
		m43: -basis.forward.dot(eye),
		m44: 1.0,
	};
}

export function finitePoint(this point: Vec3): boolean {
	return Number.isFinite(point.x) && Number.isFinite(point.y) && Number.isFinite(point.z);
}
