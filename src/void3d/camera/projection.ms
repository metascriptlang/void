import { Mat4, Vec3 } from "../../math/math3d";
import { stop } from "../stop";
import { Camera3D, CameraBasis, CameraProjection, OrthoBounds, ProjectionKind } from "./view";

function floored(a: float32): float32 { return Math.floor(a) as float32; }

// Where the eye landed and by how much it missed, in texels.
export struct SnappedEye {
	eye: Vec3;
	remainderX: float32;
	remainderY: float32;
}

// The view's extents at a low-res target size: one texel is `worldPerTexel` world units, so the
// visible world grows with the target and the margin the blit asks for is rendered rather than
// invented.
export function orthoBounds(
	this camera: Camera3D,
	texelWidth: int32,
	texelHeight: int32,
): OrthoBounds {
	const projection: CameraProjection = camera.projection;
	if (projection.kind != ProjectionKind.Orthographic) {
		stop("orthoBounds asked of a perspective camera");
	}
	const half: float32 = projection.worldPerTexel * 0.5;
	const halfWidth: float32 = (texelWidth as float32) * half;
	const halfHeight: float32 = (texelHeight as float32) * half;
	return {
		minX: -halfWidth,
		maxX: halfWidth,
		minY: -halfHeight,
		maxY: halfHeight,
		minZ: camera.nearPlane,
		maxZ: camera.farPlane,
	};
}

// h3d.Camera.makeFrustumMatrix, its orthoBounds branch: the box maps onto x and y in [-1, 1] and
// z in [0, 1].
export function projectionMatrix(this bounds: OrthoBounds): Mat4 {
	const width: float32 = 1.0 / (bounds.maxX - bounds.minX);
	const height: float32 = 1.0 / (bounds.maxY - bounds.minY);
	const depth: float32 = 1.0 / (bounds.maxZ - bounds.minZ);
	const scaleX: float32 = 2.0 * width;
	const scaleY: float32 = 2.0 * height;
	const offsetX: float32 = -(bounds.minX + bounds.maxX) * width;
	const offsetY: float32 = -(bounds.minY + bounds.maxY) * height;
	const offsetZ: float32 = -bounds.minZ * depth;
	return {
		m11: scaleX, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: scaleY, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: depth, m34: 0.0,
		m41: offsetX, m42: offsetY, m43: offsetZ, m44: 1.0,
	};
}

// The grid is the camera's own: the eye's components along `right` and `up` are measured in
// texels and floored, while the component along `forward` is left alone, because moving an
// orthographic camera along its view direction does not move the image. The remainder is the
// true position minus the snapped one, so it is in [0, 1) by construction, and the subtractions
// are exact — a float minus its own floor loses nothing.
export function snapEye(this basis: CameraBasis, eye: Vec3, worldPerTexel: float32): SnappedEye {
	const alongRight: float32 = eye.dot(basis.right) / worldPerTexel;
	const alongUp: float32 = eye.dot(basis.up) / worldPerTexel;
	const remainderX: float32 = alongRight - floored(alongRight);
	const remainderY: float32 = alongUp - floored(alongUp);
	const back: Vec3 = basis.right.scaled(remainderX * worldPerTexel) +
		basis.up.scaled(remainderY * worldPerTexel);
	return { eye: eye - back, remainderX: remainderX, remainderY: remainderY };
}

// h3d.Camera.makeFrustumMatrix's view offset: clip x gains `viewX * w`, so after the divide every
// point moves by `viewX` in normalized device space, under either projection.
export function offsetView(this m: Mat4, viewX: float32, viewY: float32): Mat4 {
	return {
		...m,
		m11: m.m11 + viewX * m.m14, m21: m.m21 + viewX * m.m24,
		m31: m.m31 + viewX * m.m34, m41: m.m41 + viewX * m.m44,
		m12: m.m12 + viewY * m.m14, m22: m.m22 + viewY * m.m24,
		m32: m.m32 + viewY * m.m34, m42: m.m42 + viewY * m.m44,
	};
}

// h3d.Camera.setFovX: the vertical field of view that shows `fovX` across a target of width over
// height `ratio`. Radians, as `fovY` is.
export function fovYOfFovX(fovX: float32, ratio: float32): float32 {
	return (2.0 * Math.atan(Math.tan(fovX * 0.5) / ratio)) as float32;
}

// h3d.Camera.distanceToDepth: the depth the pipeline stores for a point `distance` in front of
// the eye, clamped to the depth range. The orthographic arm is its own linear map, not the
// perspective curve.
export function distanceToDepth(this camera: Camera3D, distance: float32): float32 {
	const near: float32 = camera.nearPlane;
	const far: float32 = camera.farPlane;
	const clamped: float32 = Math.min(Math.max(distance, near), far) as float32;
	if (camera.projection.kind == ProjectionKind.Orthographic) {
		return (clamped - near) / (far - near);
	}
	const a: float32 = 1.0 - far / near;
	return (far / a) * (1.0 / clamped - 1.0 / near);
}

// h3d.Camera.depthToDistance, the inverse of `distanceToDepth` with the depth clamped to [0, 1].
// PENDING3D: camera-ortho-depth-linear
export function depthToDistance(this camera: Camera3D, depth: float32): float32 {
	const near: float32 = camera.nearPlane;
	const far: float32 = camera.farPlane;
	const clamped: float32 = Math.min(Math.max(depth, 0.0), 1.0) as float32;
	if (camera.projection.kind == ProjectionKind.Orthographic) {
		return near + clamped * (far - near);
	}
	const a: float32 = 1.0 - far / near;
	return 1.0 / (a / far * clamped + 1.0 / near);
}
