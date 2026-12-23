import { Mat4, Vec3 } from "../../math/math3d";

export const CAMERA_BLOCK_LENGTH: int32 = 28;
export const CAMERA_PROJECTION_X: int32 = 19;
export const CAMERA_PROJECTION_Y: int32 = 23;
export const CAMERA_EYE: int32 = 24;
export const CAMERA_NEAR: int32 = 27;

export enum ProjectionKind {
	Orthographic,
	Perspective,
}

export struct CameraProjection = match (kind: ProjectionKind) {
	ProjectionKind.Orthographic => { worldPerTexel: float32, snap: boolean },
	ProjectionKind.Perspective => { fovY: float32 },
};

export function `==`(this a: CameraProjection, b: CameraProjection): boolean {
	if (a.kind == ProjectionKind.Perspective && b.kind == ProjectionKind.Perspective) {
		return a.fovY == b.fovY;
	}
	if (a.kind == ProjectionKind.Orthographic && b.kind == ProjectionKind.Orthographic) {
		return a.worldPerTexel == b.worldPerTexel && a.snap == b.snap;
	}
	return false;
}

export struct Camera3D {
	position: Vec3;
	yaw: float32;
	pitch: float32;
	orientation: CameraBasis | null;
	nearPlane: float32;
	farPlane: float32;
	projection: CameraProjection;
	// Perspective only; null is 1. An orthographic camera scales by `worldPerTexel`.
	zoom: float32 | null;
	// Off-centre projection: the image moves by this much of normalized device space.
	viewX: float32;
	viewY: float32;
}

// The camera's own axes. With world up at +Y this is exactly Heaps' lookAt basis (`ax =
// up.cross(az)`, `ay = az.cross(ax)`), written as trigonometry instead: the axes come out
// unit-length with no normalize, and yaw and pitch are what the caller has anyway.
export struct CameraBasis {
	right: Vec3;
	up: Vec3;
	forward: Vec3;
}

// h3d.Camera.orthoBounds, in camera space: the camera matrix puts the target at the origin, so
// x and y are symmetric around it and z runs from the near plane to the far one.
export struct OrthoBounds {
	minX: float32;
	maxX: float32;
	minY: float32;
	maxY: float32;
	minZ: float32;
	maxZ: float32;
}

export struct CameraView {
	eye: Vec3;
	basis: CameraBasis;
	viewProj: Mat4;
	inverseViewProj: Mat4;
	// What the snap left over: the true eye minus the snapped one, in low-res texels along
	// `right` and `up`, each in [0, 1). blit.ms `withRemainder` puts it back as a blit offset,
	// so the image shows the true position while the scene is drawn from the snapped one.
	remainderX: float32;
	remainderY: float32;
	// The low-res target this view was resolved for.
	texelWidth: int32;
	texelHeight: int32;
	projectionX: float32;
	projectionY: float32;
	nearPlane: float32;
}

export enum CameraError {
	EmptyTarget,
	BadWorldPerTexel,
	EmptyDepthRange,
	BadFov,
	NonFinitePose,
	NonFiniteProjection,
	UnrepresentableDepthRange,
	UnprojectableView,
	BadWorldPose,
	BadOrientation,
	StaleCameraNode,
	AmbiguousOrientation,
	DetachedCameraNode,
	BadZoom,
}
