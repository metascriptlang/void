import {
	Vec3, Vec4, Mat4, Quat, vec3, normalized, quatOfRotation, EPSILON,
} from "../math/math3d";
import { LowResView, ViewPoint } from "./blit";
import { Ray } from "./ray";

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

// Where the eye landed and by how much it missed, in texels.
struct SnappedEye {
	eye: Vec3;
	remainderX: float32;
	remainderY: float32;
}

function sine(a: float32): float32 { return Math.sin(a) as float32; }
function cosine(a: float32): float32 { return Math.cos(a) as float32; }
function floored(a: float32): float32 { return Math.floor(a) as float32; }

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

function validOrientation(basis: CameraBasis): boolean {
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
		console.log("void3d: orthoBounds asked of a perspective camera");
		unreachable;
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
function snapEye(this basis: CameraBasis, eye: Vec3, worldPerTexel: float32): SnappedEye {
	const alongRight: float32 = eye.dot(basis.right) / worldPerTexel;
	const alongUp: float32 = eye.dot(basis.up) / worldPerTexel;
	const remainderX: float32 = alongRight - floored(alongRight);
	const remainderY: float32 = alongUp - floored(alongUp);
	const back: Vec3 = basis.right.scaled(remainderX * worldPerTexel) +
		basis.up.scaled(remainderY * worldPerTexel);
	return { eye: eye - back, remainderX: remainderX, remainderY: remainderY };
}

export function resolve(
	this camera: Camera3D,
	texelWidth: int32,
	texelHeight: int32,
): Result<CameraView, CameraError> {
	if (texelWidth <= 0 || texelHeight <= 0) {
		return Result.err(CameraError.EmptyTarget);
	}
	if (!camera.position.finitePoint()) {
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
	const basis: CameraBasis = camera.basisOf();
	let placed: SnappedEye = { eye: camera.position, remainderX: 0.0, remainderY: 0.0 };
	let matrix: Mat4;
	const projection: CameraProjection = camera.projection;
	match (projection.kind) {
		ProjectionKind.Orthographic => {
			if (!Number.isFinite(projection.worldPerTexel) || projection.worldPerTexel <= 0.0) {
				return Result.err(CameraError.BadWorldPerTexel);
			}
			if (projection.snap) {
				placed = basis.snapEye(camera.position, projection.worldPerTexel);
			}
			matrix = camera.orthoBounds(texelWidth, texelHeight).projectionMatrix();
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
				((zoom ?? 1.0) as float64 / Math.tan(projection.fovY * 0.5)) as float32;
			const scaleX: float32 = scaleY * (texelHeight as float32) / (texelWidth as float32);
			const depth: float32 = camera.farPlane / (camera.farPlane - camera.nearPlane);
			if (depth <= 1.0) {
				return Result.err(CameraError.UnrepresentableDepthRange);
			}
			const offsetZ: float32 = -camera.nearPlane * depth;
			matrix = {
				m11: scaleX, m12: 0.0, m13: 0.0, m14: 0.0,
				m21: 0.0, m22: scaleY, m23: 0.0, m24: 0.0,
				m31: 0.0, m32: 0.0, m33: depth, m34: 1.0,
				m41: 0.0, m42: 0.0, m43: offsetZ, m44: 0.0,
			};
		},
	}
	if (camera.viewX != 0.0 || camera.viewY != 0.0) {
		matrix = matrix.offsetView(camera.viewX, camera.viewY);
	}
	if (!Number.isFinite(matrix.m11) || !Number.isFinite(matrix.m22) ||
		!Number.isFinite(matrix.m33) || !Number.isFinite(matrix.m43)) {
		return Result.err(CameraError.NonFiniteProjection);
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

// h3d.Camera.makeFrustumMatrix's view offset: clip x gains `viewX * w`, so after the divide every
// point moves by `viewX` in normalized device space, under either projection.
function offsetView(this m: Mat4, viewX: float32, viewY: float32): Mat4 {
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

// h3d.Camera.getFrustumCorners: the world corners of the view between depths `zMin` and `zMax`,
// each plane top-left, top-right, bottom-right, bottom-left, the near plane first.
export function frustumCorners(this view: CameraView, zMax: float32, zMin: float32): Vec3[] {
	const corners: Vec3[] = [];
	for (const depth of [zMin, zMax]) {
		corners.push(unproject({ x: -1.0, y: 1.0 }, depth, view.inverseViewProj));
		corners.push(unproject({ x: 1.0, y: 1.0 }, depth, view.inverseViewProj));
		corners.push(unproject({ x: 1.0, y: -1.0 }, depth, view.inverseViewProj));
		corners.push(unproject({ x: -1.0, y: -1.0 }, depth, view.inverseViewProj));
	}
	return corners;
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

// Normalized device coordinates of a continuous low-res texel coordinate, and back. The texel
// coordinate is in the target's row order, which is the framebuffer's: row 0 is the top on D3D11
// and Metal and the bottom on GL (gpu3d `originTopLeft`), so this is the flag the blit already
// takes.
function ndcOf(texel: ViewPoint, width: int32, height: int32, originTopLeft: boolean): ViewPoint {
	const across: float32 = texel.x * 2.0 / (width as float32) - 1.0;
	const down: float32 = texel.y * 2.0 / (height as float32);
	const up: float32 = originTopLeft ? 1.0 - down : down - 1.0;
	return { x: across, y: up };
}

function texelOf(ndc: ViewPoint, width: int32, height: int32, originTopLeft: boolean): ViewPoint {
	const across: float32 = (ndc.x + 1.0) * 0.5 * (width as float32);
	const down: float32 = originTopLeft ? 1.0 - ndc.y : ndc.y + 1.0;
	const row: float32 = down * 0.5 * (height as float32);
	return { x: across, y: row };
}

// h3d.Camera.project: a world point to the framebuffer pixel the blit puts it on, with the depth
// the pipeline sees in z. The path is the scene's viewProj, then the low-res texel grid, then
// the blit's own mapping (blit.ms `framebufferAt`), which makes it the inverse of
// `rayFromScreen` down to the shader's floor. Continuous, not rounded: Heaps' `snapToPixel` is
// the caller's business.
export function project(
	this view: CameraView,
	point: Vec3,
	blit: LowResView,
	originTopLeft: boolean,
): Vec3 {
	const clip: Vec4 = pointAt(point) * view.viewProj;
	const inverseW: float32 = 1.0 / clip.w;
	const ndc: ViewPoint = { x: clip.x * inverseW, y: clip.y * inverseW };
	const texel: ViewPoint = texelOf(ndc, view.texelWidth, view.texelHeight, originTopLeft);
	const pixel: ViewPoint = blit.framebufferAt(texel.x, texel.y);
	return vec3(pixel.x, pixel.y, clip.z * inverseW);
}

// h3d.Camera.rayFromScreen: the ray through a framebuffer pixel, from the near plane to the far
// one. Going back through the blit is what makes the argument a framebuffer pixel and not a
// low-res texel — the same `texel = (fragment + offset) / scale` the blit shader runs, minus its
// floor (blit.ms `texelAt`).
export function rayFromScreen(
	this view: CameraView,
	framebufferX: float32,
	framebufferY: float32,
	blit: LowResView,
	originTopLeft: boolean,
): Ray {
	const texel: ViewPoint = blit.texelAt(framebufferX, framebufferY);
	const ndc: ViewPoint = ndcOf(texel, view.texelWidth, view.texelHeight, originTopLeft);
	const atNear: Vec3 = unproject(ndc, 0.0, view.inverseViewProj);
	const atFar: Vec3 = unproject(ndc, 1.0, view.inverseViewProj);
	return Ray.fromPoints(atNear, atFar);
}

function pointAt(p: Vec3): Vec4 {
	return { x: p.x, y: p.y, z: p.z, w: 1.0 };
}

// h3d.Camera.unproject: a point of the [-1, 1] x [-1, 1] x [0, 1] view volume back to the world.
function unproject(ndc: ViewPoint, depth: float32, inverseViewProj: Mat4): Vec3 {
	const volume: Vec4 = { x: ndc.x, y: ndc.y, z: depth, w: 1.0 };
	const clip: Vec4 = volume * inverseViewProj;
	const inverseW: float32 = 1.0 / clip.w;
	return vec3(clip.x * inverseW, clip.y * inverseW, clip.z * inverseW);
}

function finitePoint(this point: Vec3): boolean {
	return Number.isFinite(point.x) && Number.isFinite(point.y) && Number.isFinite(point.z);
}

function supportsScreenRays(this inverseViewProj: Mat4): boolean {
	for (let sample = 0; sample < 5; sample++) {
		const x: float32 = sample == 4 ? 0.0 : (sample & 1) == 0 ? -1.0 : 1.0;
		const y: float32 = sample == 4 ? 0.0 : (sample & 2) == 0 ? -1.0 : 1.0;
		const ndc: ViewPoint = { x: x, y: y };
		const atNear: Vec3 = unproject(ndc, 0.0, inverseViewProj);
		const atFar: Vec3 = unproject(ndc, 1.0, inverseViewProj);
		if (!atNear.finitePoint() || !atFar.finitePoint()) { return false; }
		const ray: Ray = Ray.fromPoints(atNear, atFar);
		if (!ray.direction.finitePoint() || ray.direction.lengthSquared() <= 0.0) { return false; }
	}
	return true;
}
