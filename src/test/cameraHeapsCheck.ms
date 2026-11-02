// The camera's zoom, off-centre view, horizontal field of view, frustum corners and depth
// conversions, each against the formula it ports, computed here in float64.

import {
	Camera3D,
	CameraView,
	CameraError,
	CameraBasis,
	ProjectionKind,
	fovYOfFovX,
	makeCameraMatrix,
} from "../void3d/camera";
import { Vec3, Mat4, vec3 } from "../math/math3d";

const WIDTH: int32 = 640;
const HEIGHT: int32 = 360;

function perspective(): Camera3D {
	return {
		position: vec3(3.0, 2.0, 5.0),
		yaw: 0.4,
		pitch: 0.3,
		nearPlane: 0.5,
		farPlane: 40.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.9 },
	};
}

function orthographic(): Camera3D {
	return {
		position: vec3(-1.0, 4.0, 2.0),
		yaw: 0.785398,
		pitch: 0.6,
		nearPlane: -50.0,
		farPlane: 50.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.05, snap: false },
	};
}

function resolved(camera: Camera3D): CameraView {
	const result: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (result.ok) { return result.value; }
	console.log("cameraHeapsCheck: resolve failed", result.error);
	unreachable;
}

function refusal(camera: Camera3D): CameraError | null {
	const result: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	return result.ok ? null : result.error;
}

function cells(m: Mat4): float32[] {
	return [
		m.m11, m.m12, m.m13, m.m14, m.m21, m.m22, m.m23, m.m24,
		m.m31, m.m32, m.m33, m.m34, m.m41, m.m42, m.m43, m.m44,
	];
}

function identical(a: Mat4, b: Mat4): boolean {
	const x: float32[] = cells(a);
	const y: float32[] = cells(b);
	for (let i = 0; i < 16; i++) {
		if (x[i] != y[i] || (1.0 / x[i]) != (1.0 / y[i])) { return false; }
	}
	return true;
}

function close(a: float32, b: float64): boolean {
	return Math.abs((a as float64) - b) <= 1e-5 * Math.max(1.0, Math.abs(b));
}

function closeMat(a: Mat4, b: Mat4): boolean {
	const x: float32[] = cells(a);
	const y: float32[] = cells(b);
	for (let i = 0; i < 16; i++) {
		if (!close(x[i], y[i] as float64)) { return false; }
	}
	return true;
}

function closeVec(a: Vec3, b: Vec3): boolean {
	return close(a.x, b.x as float64) && close(a.y, b.y as float64) && close(a.z, b.z as float64);
}

// The perspective matrix as the reference builds it: the horizontal half angle from the vertical
// one and the ratio, then `zoom / tan(halfFovX)` across and that times the ratio up.
function oraclePerspective(camera: Camera3D, zoom: float64, viewX: float64, viewY: float64): Mat4 {
	const projection = camera.projection;
	if (projection.kind != ProjectionKind.Perspective) { unreachable; }
	const ratio: float64 = (WIDTH as float64) / (HEIGHT as float64);
	const near: float64 = camera.nearPlane as float64;
	const far: float64 = camera.farPlane as float64;
	const halfFovX: float64 = Math.atan(Math.tan((projection.fovY as float64) * 0.5) * ratio);
	const scale: float64 = zoom / Math.tan(halfFovX);
	return {
		m11: scale as float32, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: (scale * ratio) as float32, m23: 0.0, m24: 0.0,
		m31: viewX as float32, m32: viewY as float32, m33: (far / (far - near)) as float32, m34: 1.0,
		m41: 0.0, m42: 0.0, m43: (-(near * far) / (far - near)) as float32, m44: 0.0,
	};
}

function oracleOrtho(camera: Camera3D, viewX: float64, viewY: float64): Mat4 {
	const projection = camera.projection;
	if (projection.kind != ProjectionKind.Orthographic) { unreachable; }
	const halfWidth: float64 = (WIDTH as float64) * (projection.worldPerTexel as float64) * 0.5;
	const halfHeight: float64 = (HEIGHT as float64) * (projection.worldPerTexel as float64) * 0.5;
	const near: float64 = camera.nearPlane as float64;
	const far: float64 = camera.farPlane as float64;
	const w: float64 = 1.0 / (2.0 * halfWidth);
	const h: float64 = 1.0 / (2.0 * halfHeight);
	const d: float64 = 1.0 / (far - near);
	return {
		m11: (2.0 * w) as float32, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: (2.0 * h) as float32, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: d as float32, m34: 0.0,
		m41: viewX as float32, m42: viewY as float32, m43: (-near * d) as float32, m44: 1.0,
	};
}

function cameraMatrixOf(camera: Camera3D): Mat4 {
	const basis: CameraBasis = camera.basisOf();
	return basis.makeCameraMatrix(camera.position);
}

test "a perspective view with zoom and an off-centre offset matches the reference matrix" {
	const camera: Camera3D = { ...perspective(), zoom: 1.7, viewX: 0.25, viewY: -0.4 };
	const expected: Mat4 = cameraMatrixOf(camera) * oraclePerspective(camera, 1.7, 0.25, -0.4);
	assert closeMat(resolved(camera).viewProj, expected);
	const plain: Mat4 = cameraMatrixOf(camera) * oraclePerspective(camera, 1.0, 0.0, 0.0);
	assert closeMat(resolved(perspective()).viewProj, plain);
}

test "an orthographic view with an off-centre offset matches the reference matrix" {
	const camera: Camera3D = { ...orthographic(), viewX: -0.3, viewY: 0.15 };
	assert closeMat(resolved(camera).viewProj, cameraMatrixOf(camera) * oracleOrtho(camera, -0.3, 0.15));
	assert closeMat(
		resolved(orthographic()).viewProj, cameraMatrixOf(camera) * oracleOrtho(camera, 0.0, 0.0),
	);
}

test "the view offset moves the image centre by that much of device space" {
	for (const base of [perspective(), orthographic()]) {
		const camera: Camera3D = { ...base, viewX: 0.25, viewY: -0.4 };
		const view: CameraView = resolved(camera);
		const ahead: Vec3 = camera.position + view.basis.forward.scaled(5.0);
		const centre: Vec3 = ahead.project(view.viewProj);
		assert close(centre.x, 0.25) && close(centre.y, -0.4);
	}
}

test "defaults leave both projections bit for bit as they were" {
	const camera: Camera3D = perspective();
	const projection = camera.projection;
	if (projection.kind != ProjectionKind.Perspective) { unreachable; }
	const scaleY: float32 = (1.0 / Math.tan(projection.fovY * 0.5)) as float32;
	const scaleX: float32 = scaleY * (HEIGHT as float32) / (WIDTH as float32);
	const depth: float32 = camera.farPlane / (camera.farPlane - camera.nearPlane);
	const centred: Mat4 = {
		m11: scaleX, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: scaleY, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: depth, m34: 1.0,
		m41: 0.0, m42: 0.0, m43: -camera.nearPlane * depth, m44: 0.0,
	};
	const before: Mat4 = cameraMatrixOf(camera) * centred;
	assert identical(resolved(camera).viewProj, before);
	assert identical(resolved({ ...camera, zoom: 1.0 }).viewProj, before);

	const flat: Camera3D = orthographic();
	const flatBefore: Mat4 =
		cameraMatrixOf(flat) * flat.orthoBounds(WIDTH, HEIGHT).projectionMatrix();
	assert identical(resolved(flat).viewProj, flatBefore);
}

test "a horizontal field of view gives the vertical one that spans it" {
	const fovX: float32 = 1.4;
	const ratio: float32 = (WIDTH as float32) / (HEIGHT as float32);
	const fovY: float32 = fovYOfFovX(fovX, ratio);
	const reference: float64 = 2.0 * Math.atan(Math.tan(1.4 * 0.5) / (ratio as float64));
	assert close(fovY, reference);
	const camera: Camera3D = {
		...perspective(), projection: { kind: ProjectionKind.Perspective, fovY: fovY },
	};
	assert close(resolved(camera).projectionX, 1.0 / Math.tan(1.4 * 0.5));
}

test "frustum corners land on the corners of the view volume" {
	const zoomed: Camera3D = { ...perspective(), zoom: 1.3, viewX: 0.1 };
	for (const camera of [zoomed, orthographic()]) {
		const view: CameraView = resolved(camera);
		const corners: Vec3[] = view.frustumCorners(1.0, 0.0);
		assert corners.length == 8;
		const xs: float32[] = [-1.0, 1.0, 1.0, -1.0];
		const ys: float32[] = [1.0, 1.0, -1.0, -1.0];
		for (let i = 0; i < 8; i++) {
			const back: Vec3 = corners[i].project(view.viewProj);
			assert close(back.x, xs[i % 4] as float64) && close(back.y, ys[i % 4] as float64);
			assert close(back.z, i < 4 ? 0.0 : 1.0);
		}
		const half: Vec3[] = view.frustumCorners(0.5, 0.25);
		assert close(half[0].project(view.viewProj).z, 0.25);
		assert close(half[6].project(view.viewProj).z, 0.5);
	}
	const view: CameraView = resolved(perspective());
	const near: Vec3[] = view.frustumCorners(1.0, 0.0);
	const ahead: Vec3 = near[0] - view.eye;
	assert close(ahead.dot(view.basis.forward), 0.5);
}

test "distance and depth convert both ways and agree with the projection" {
	for (const camera of [perspective(), orthographic()]) {
		const view: CameraView = resolved(camera);
		assert close(camera.distanceToDepth(camera.nearPlane), 0.0);
		assert close(camera.distanceToDepth(camera.farPlane), 1.0);
		for (const distance of [1.0, 3.5, 12.0, 39.0] as float32[]) {
			const depth: float32 = camera.distanceToDepth(distance);
			const point: Vec3 = view.eye + view.basis.forward.scaled(distance);
			assert close(point.project(view.viewProj).z, depth as float64);
			assert Math.abs(camera.depthToDistance(depth) - distance) <= 1e-4 * distance;
		}
		assert camera.distanceToDepth(camera.farPlane * 2.0) == camera.distanceToDepth(camera.farPlane);
		assert camera.depthToDistance(-1.0) == camera.depthToDistance(0.0);
		assert close(camera.depthToDistance(2.0), camera.farPlane as float64);
	}
	const camera: Camera3D = perspective();
	const near: float64 = camera.nearPlane as float64;
	const far: float64 = camera.farPlane as float64;
	const reference: float64 = (far / (1.0 - far / near)) * (1.0 / 3.5 - 1.0 / near);
	assert close(camera.distanceToDepth(3.5), reference);
}

test "a zoom or offset that cannot be honoured is refused by name" {
	assert refusal({ ...perspective(), zoom: 0.0 }) == CameraError.BadZoom;
	assert refusal({ ...perspective(), zoom: -2.0 }) == CameraError.BadZoom;
	assert refusal({ ...perspective(), zoom: NaN as float32 }) == CameraError.BadZoom;
	assert refusal({ ...orthographic(), zoom: 2.0 }) == CameraError.BadZoom;
	assert refusal({ ...perspective(), viewX: Infinity as float32 }) == CameraError.NonFiniteProjection;
	assert refusal({ ...orthographic(), viewY: NaN as float32 }) == CameraError.NonFiniteProjection;
}
