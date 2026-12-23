import { Mat4 } from "../../math/math3d";
import { finiteVec } from "../colliderMath";
import { validOrientation } from "./basis";
import { SnappedEye, offsetView, snapEye } from "./projection";
import { supportsScreenRays } from "./screen";
import {
	CAMERA_EYE, CAMERA_NEAR, CAMERA_PROJECTION_X, CAMERA_PROJECTION_Y, Camera3D, CameraBasis,
	CameraError, CameraProjection, CameraView, ProjectionKind,
} from "./view";

export function resolve(
	this camera: Camera3D,
	texelWidth: int32,
	texelHeight: int32,
): Result<CameraView, CameraError> {
	if (texelWidth <= 0 || texelHeight <= 0) {
		return Result.err(CameraError.EmptyTarget);
	}
	const _pose = try camera.checkPose();
	let matrix: Mat4 = try camera.projectionFor(texelWidth, texelHeight);
	if (camera.viewX != 0.0 || camera.viewY != 0.0) {
		matrix = matrix.offsetView(camera.viewX, camera.viewY);
	}
	if (!Number.isFinite(matrix.m11) || !Number.isFinite(matrix.m22) ||
		!Number.isFinite(matrix.m33) || !Number.isFinite(matrix.m43)) {
		return Result.err(CameraError.NonFiniteProjection);
	}
	const basis: CameraBasis = camera.basisOf();
	const projection: CameraProjection = camera.projection;
	let placed: SnappedEye = { eye: camera.position, remainderX: 0.0, remainderY: 0.0 };
	if (projection.kind == ProjectionKind.Orthographic && projection.snap) {
		placed = basis.snapEye(camera.position, projection.worldPerTexel);
	}
	const cameraMatrix: Mat4 = basis.makeCameraMatrix(placed.eye);
	const viewProj: Mat4 = cameraMatrix * matrix;
	const inverseViewProj: Mat4 = viewProj.inverse();
	if (projection.kind == ProjectionKind.Perspective && !inverseViewProj.supportsScreenRays()) {
		return Result.err(CameraError.UnprojectableView);
	}
	return Result.ok({
		eye: placed.eye,
		basis: basis,
		viewProj: viewProj,
		inverseViewProj: inverseViewProj,
		remainderX: placed.remainderX,
		remainderY: placed.remainderY,
		texelWidth: texelWidth,
		texelHeight: texelHeight,
		projectionX: matrix.m11,
		projectionY: matrix.m22,
		nearPlane: camera.nearPlane,
	});
}

function checkPose(this camera: Camera3D): Result<void, CameraError> {
	if (!finiteVec(camera.position)) {
		return Result.err(CameraError.NonFinitePose);
	}
	const orientation: CameraBasis | null = camera.orientation;
	if (orientation === null) {
		if (!Number.isFinite(camera.yaw) || !Number.isFinite(camera.pitch)) {
			return Result.err(CameraError.NonFinitePose);
		}
	} else if (camera.yaw != 0.0 || camera.pitch != 0.0) {
		return Result.err(CameraError.AmbiguousOrientation);
	} else if (!validOrientation(orientation)) {
		return Result.err(CameraError.BadOrientation);
	}
	if (!Number.isFinite(camera.nearPlane) || !Number.isFinite(camera.farPlane) ||
		camera.farPlane <= camera.nearPlane) {
		return Result.err(CameraError.EmptyDepthRange);
	}
	if (!Number.isFinite(camera.viewX) || !Number.isFinite(camera.viewY)) {
		return Result.err(CameraError.NonFiniteProjection);
	}
	const zoom: float32 | null = camera.zoom;
	// PENDING3D: camera-zoom-ortho-refused
	if (zoom !== null && (camera.projection.kind != ProjectionKind.Perspective ||
		!Number.isFinite(zoom) || zoom <= 0.0)) {
		return Result.err(CameraError.BadZoom);
	}
	return Result.ok(null);
}

function projectionFor(
	this camera: Camera3D,
	texelWidth: int32,
	texelHeight: int32,
): Result<Mat4, CameraError> {
	const projection: CameraProjection = camera.projection;
	match (projection.kind) {
		ProjectionKind.Orthographic => {
			if (!Number.isFinite(projection.worldPerTexel) || projection.worldPerTexel <= 0.0) {
				return Result.err(CameraError.BadWorldPerTexel);
			}
			return Result.ok(camera.orthoBounds(texelWidth, texelHeight).projectionMatrix());
		},
		ProjectionKind.Perspective => {
			if (!Number.isFinite(projection.fovY) ||
				projection.fovY <= 0.0 || projection.fovY >= 3.141592653589793) {
				return Result.err(CameraError.BadFov);
			}
			if (camera.nearPlane <= 0.0) {
				return Result.err(CameraError.EmptyDepthRange);
			}
			const scaleY: float32 =
				((camera.zoom ?? 1.0) as float64 / Math.tan(projection.fovY * 0.5)) as float32;
			const scaleX: float32 = scaleY * (texelHeight as float32) / (texelWidth as float32);
			const depth: float32 = camera.farPlane / (camera.farPlane - camera.nearPlane);
			if (depth <= 1.0) {
				return Result.err(CameraError.UnrepresentableDepthRange);
			}
			const offsetZ: float32 = -camera.nearPlane * depth;
			return Result.ok({
				m11: scaleX, m12: 0.0, m13: 0.0, m14: 0.0,
				m21: 0.0, m22: scaleY, m23: 0.0, m24: 0.0,
				m31: 0.0, m32: 0.0, m33: depth, m34: 1.0,
				m41: 0.0, m42: 0.0, m43: offsetZ, m44: 0.0,
			});
		},
	}
}

// The scene programs' camera block: viewProj in upload order, then the world-space right and up
// the billboard program builds its quads from, then the eye its facing and stretched quads aim
// at (shader3d.ms `VertexParams`).
export function writeCameraBlock(this view: CameraView, out: Span<float32>): void {
	view.viewProj.writeTo(out, 0);
	out[16] = view.basis.right.x;
	out[17] = view.basis.right.y;
	out[18] = view.basis.right.z;
	out[CAMERA_PROJECTION_X] = view.projectionX;
	out[20] = view.basis.up.x;
	out[21] = view.basis.up.y;
	out[22] = view.basis.up.z;
	out[CAMERA_PROJECTION_Y] = view.projectionY;
	out[CAMERA_EYE] = view.eye.x;
	out[CAMERA_EYE + 1] = view.eye.y;
	out[CAMERA_EYE + 2] = view.eye.z;
	out[CAMERA_NEAR] = view.nearPlane;
}
