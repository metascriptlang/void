// M4: the orthographic camera, its snap to the low-res texel grid, and the screen mapping it
// shares with the blit. All of it is arithmetic, so none of it needs a GPU.

import {
	Camera3D,
	CameraProjection,
	ProjectionKind,
	CameraView,
	CameraError,
	CameraBasis,
	OrthoBounds,
	lookAtBasis,
	lookAtRotation,
	makeCameraMatrix,
} from "../void3d/camera";
import { LowResView, lowResView } from "../void3d/blit";
import { Ray } from "../void3d/ray";
import { Vec3, Mat4, vec3, identity, rotationZ, scaling, toMatrix, transformDirection, translation } from "../math/math3d";
import { approx } from "./helpers";

// The campfire's camera, and its rule for the texel size: 20 world units across the low-res
// image's short side (src/examples/campfireScene.ms).
const YAW: float32 = 0.785398;
const PITCH: float32 = 0.6;
const UNITS_ON_SHORT_SIDE: float32 = 20.0;
const TEXEL_WIDTH: int32 = 640;
const TEXEL_HEIGHT: int32 = 360;
const WORLD_PER_TEXEL: float32 = UNITS_ON_SHORT_SIDE / 360.0;
const PREVIEW_PER_TEXEL: float32 = UNITS_ON_SHORT_SIDE / 180.0;
const TOP_LEFT: boolean = true;
const BOTTOM_LEFT: boolean = false;

const NO_BASIS: CameraBasis = {
	right: vec3(0.0, 0.0, 0.0),
	up: vec3(0.0, 0.0, 0.0),
	forward: vec3(0.0, 0.0, 0.0),
};

const NO_VIEW: CameraView = {
	eye: vec3(0.0, 0.0, 0.0),
	basis: NO_BASIS,
	viewProj: identity(),
	inverseViewProj: identity(),
	remainderX: 0.0,
	remainderY: 0.0,
	texelWidth: 0,
	texelHeight: 0,
	projectionX: 0.0,
	projectionY: 0.0,
	nearPlane: 0.0,
};

const NO_LOW_RES: LowResView = { width: 0, height: 0, scale: 0, offsetX: 0.0, offsetY: 0.0 };

function snapping(snap: boolean): Camera3D {
	return {
		position: vec3(0.0, 0.0, 0.0),
		yaw: YAW,
		pitch: PITCH,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: snap,
		},
		nearPlane: -50.0,
		farPlane: 50.0,
	};
}

// The camera looking at a target `texels` along its own right axis.
function slid(snap: boolean, texels: float32): Camera3D {
	const base: Camera3D = snapping(snap);
	return { ...base, position: base.basisOf().right.scaled(texels * WORLD_PER_TEXEL) };
}

function viewOf(camera: Camera3D): CameraView {
	return try camera.resolve(TEXEL_WIDTH, TEXEL_HEIGHT) catch NO_VIEW;
}

// The blit of a 1280x720 framebuffer at the campfire's settings: 640x360 texels at 2x.
function blitOf(margin: int32): LowResView {
	return try lowResView(1280, 720, 360, 1, margin) catch NO_LOW_RES;
}

// Where the eye sits along an axis, counted in texels.
function texelsAlong(view: CameraView, axis: Vec3): float32 {
	return view.eye.dot(axis) / WORLD_PER_TEXEL;
}

// How far a texel count is from the nearest whole texel. Not `x - floor(x)`: a count that
// lands a hair below a whole texel is on the grid too.
function offGrid(texels: float32): float32 {
	const under: float32 = texels - (Math.floor(texels) as float32);
	return under < 0.5 ? under : 1.0 - under;
}

function nearVec(a: Vec3, b: Vec3): boolean {
	return approx(a.x, b.x) && approx(a.y, b.y) && approx(a.z, b.z);
}

test "the basis is orthonormal and looks down from the yaw" {
	const basis: CameraBasis = snapping(false).basisOf();
	assert approx(basis.right.length(), 1.0);
	assert approx(basis.up.length(), 1.0);
	assert approx(basis.forward.length(), 1.0);
	assert approx(basis.right.dot(basis.up), 0.0);
	assert approx(basis.right.dot(basis.forward), 0.0);
	assert approx(basis.up.dot(basis.forward), 0.0);
	// Pitched down: the view direction points below the horizon and the up axis stays above it.
	assert basis.forward.y < 0.0 && basis.up.y > 0.0;
	// Yaw only turns around Y, so right stays level.
	assert approx(basis.right.y, 0.0);
}

test "the target is the middle of the image and the depth range fills [0, 1]" {
	const camera: Camera3D = snapping(false);
	const view: CameraView = viewOf(camera);
	const middle: Vec3 = camera.position.project(view.viewProj);
	assert approx(middle.x, 0.0) && approx(middle.y, 0.0);
	assert approx(middle.z, 0.5);
	const atNear: Vec3 = view.basis.forward.scaled(camera.nearPlane).project(view.viewProj);
	const atFar: Vec3 = view.basis.forward.scaled(camera.farPlane).project(view.viewProj);
	assert approx(atNear.z, 0.0) && approx(atFar.z, 1.0);
	// A corner of the low-res image is a corner of the view volume.
	const across: float32 = (TEXEL_WIDTH as float32) * WORLD_PER_TEXEL * 0.5;
	const corner: Vec3 = view.basis.right.scaled(across).project(view.viewProj);
	assert approx(corner.x, 1.0) && approx(corner.y, 0.0);
}

test "ortho bounds follow the low-res view, its divisor and its margin" {
	const camera: Camera3D = snapping(false);
	const full: OrthoBounds = camera.orthoBounds(TEXEL_WIDTH, TEXEL_HEIGHT);
	assert approx(full.maxX - full.minX, (TEXEL_WIDTH as float32) * WORLD_PER_TEXEL);
	assert approx(full.maxY - full.minY, UNITS_ON_SHORT_SIDE);
	assert approx(full.minX, -full.maxX) && approx(full.minY, -full.maxY);
	assert full.minZ == camera.nearPlane && full.maxZ == camera.farPlane;

	// The preview halves the target and doubles the texel, so it covers the same world.
	const preview: LowResView = try lowResView(1280, 720, 360, 2, 0) catch NO_LOW_RES;
	const halved: Camera3D = {
		...camera,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: PREVIEW_PER_TEXEL, snap: false,
		},
	};
	const smaller: OrthoBounds = halved.orthoBounds(preview.width, preview.height);
	assert preview.width == 320 && preview.height == 180;
	assert approx(smaller.maxX - smaller.minX, full.maxX - full.minX);
	assert approx(smaller.maxY - smaller.minY, full.maxY - full.minY);

	// A margin of one texel is one more texel of world on every side, drawn rather than
	// invented, which is what lets the blit shift the image without sampling past the edge.
	const bordered: LowResView = blitOf(1);
	const grown: OrthoBounds = camera.orthoBounds(bordered.width, bordered.height);
	assert bordered.width == TEXEL_WIDTH + 2 && bordered.height == TEXEL_HEIGHT + 2;
	assert approx(grown.maxX - full.maxX, WORLD_PER_TEXEL);
	assert approx(grown.maxY - full.maxY, WORLD_PER_TEXEL);
}

test "the snap holds the eye still inside a texel and the remainder rises with it" {
	const steps: Vec<float32> = [0.1, 0.3, 0.5, 0.7, 0.9];
	const first: CameraView = viewOf(slid(true, steps[0]));
	for (const step of steps) {
		const view: CameraView = viewOf(slid(true, step));
		assert nearVec(view.eye, first.eye);
		assert approx(view.remainderX, step);
		assert approx(view.remainderY, 0.0);
	}
}

test "a whole texel of travel moves the snapped eye exactly one texel" {
	const before: CameraView = viewOf(slid(true, 0.4));
	const after: CameraView = viewOf(slid(true, 1.4));
	const right: Vec3 = snapping(true).basisOf().right;
	assert approx(texelsAlong(after, right) - texelsAlong(before, right), 1.0);
	assert approx(after.remainderX, before.remainderX);
}

test "the remainder stays in [0, 1) and the eye stays on the grid" {
	const offsets: Vec<float32> = [-7.75, -1.4, -0.2, 0.0, 0.05, 2.5, 3.999, 41.25];
	const basis: CameraBasis = snapping(true).basisOf();
	for (const offset of offsets) {
		const camera: Camera3D = {
			...snapping(true),
			position: basis.right.scaled(offset * WORLD_PER_TEXEL) +
				basis.up.scaled(offset * 0.5 * WORLD_PER_TEXEL),
		};
		const view: CameraView = viewOf(camera);
		assert view.remainderX >= 0.0 && view.remainderX < 1.0;
		assert view.remainderY >= 0.0 && view.remainderY < 1.0;
		// The snapped eye sits on a texel of the grid, and the remainder is what is left of the
		// way there: snapped + remainder is the position asked for.
		const alongRight: float32 = texelsAlong(view, basis.right);
		assert approx(offGrid(alongRight), 0.0);
		assert approx(alongRight + view.remainderX, offset);
	}
}

test "no snap leaves the camera where it was asked to be" {
	const camera: Camera3D = slid(false, 0.37);
	const view: CameraView = viewOf(camera);
	assert view.remainderX == 0.0 && view.remainderY == 0.0;
	assert nearVec(view.eye, camera.position);
}

test "the snap and the blit's remainder cancel, in both row orders" {
	const point: Vec3 = vec3(1.5, 0.75, -2.25);
	const loose: CameraView = viewOf(slid(false, 3.4));
	const snapped: CameraView = viewOf(slid(true, 3.4));
	const plain: LowResView = blitOf(1);
	const shifted: LowResView = plain.withRemainder(
		snapped.remainderX,
		snapped.remainderY,
		TOP_LEFT,
	);
	const loosely: Vec3 = loose.project(point, plain, TOP_LEFT);
	const snaply: Vec3 = snapped.project(point, shifted, TOP_LEFT);
	assert approx(loosely.x, snaply.x) && approx(loosely.y, snaply.y);

	const upward: LowResView = plain.withRemainder(
		snapped.remainderX,
		snapped.remainderY,
		BOTTOM_LEFT,
	);
	const below: Vec3 = loose.project(point, plain, BOTTOM_LEFT);
	const snappedBelow: Vec3 = snapped.project(point, upward, BOTTOM_LEFT);
	assert approx(below.x, snappedBelow.x) && approx(below.y, snappedBelow.y);
}

test "project and rayFromScreen are inverses through the blit" {
	const view: CameraView = viewOf(slid(true, 2.6));
	const blit: LowResView = blitOf(1);
	const points: Vec<Vec3> = [
		vec3(0.0, 0.0, 0.0),
		vec3(3.25, 1.5, -4.0),
		vec3(-6.5, 0.25, 7.75),
	];
	for (const point of points) {
		const screen: Vec3 = view.project(point, blit, TOP_LEFT);
		const ray: Ray = view.rayFromScreen(screen.x, screen.y, blit, TOP_LEFT);
		// Orthographic: the ray runs along the view direction and the point lies on it.
		assert nearVec(ray.direction, view.basis.forward);
		const toPoint: Vec3 = point - ray.origin;
		assert approx(toPoint.dot(view.basis.right), 0.0);
		assert approx(toPoint.dot(view.basis.up), 0.0);
	}
}

test "rayFromScreen reads the framebuffer, not the low-res target" {
	const view: CameraView = viewOf(snapping(false));
	const blit: LowResView = blitOf(0);
	// Two framebuffer pixels inside one texel are the same texel, so their rays are one texel
	// apart at most; two pixels a whole scale apart are exactly one texel apart.
	const step: float32 = blit.scale as float32;
	const first: Ray = view.rayFromScreen(100.0, 100.0, blit, TOP_LEFT);
	const nudged: Ray = view.rayFromScreen(101.0, 100.0, blit, TOP_LEFT);
	const stepped: Ray = view.rayFromScreen(100.0 + step, 100.0, blit, TOP_LEFT);
	const nudge: float32 = (nudged.origin - first.origin).dot(view.basis.right);
	const whole: float32 = (stepped.origin - first.origin).dot(view.basis.right);
	assert approx(whole, WORLD_PER_TEXEL);
	assert approx(nudge, WORLD_PER_TEXEL / step);
	// Top-left row order: going down the framebuffer goes down the camera's up axis.
	const lower: Ray = view.rayFromScreen(100.0, 100.0 + step, blit, TOP_LEFT);
	assert approx((lower.origin - first.origin).dot(view.basis.up), -WORLD_PER_TEXEL);
	const bottomFirst: Ray = view.rayFromScreen(100.0, 100.0, blit, BOTTOM_LEFT);
	const higher: Ray = view.rayFromScreen(100.0, 100.0 + step, blit, BOTTOM_LEFT);
	assert approx((higher.origin - bottomFirst.origin).dot(view.basis.up), WORLD_PER_TEXEL);
}

test "a camera that cannot be resolved says which part is wrong" {
	const camera: Camera3D = snapping(true);
	const empty: Result<CameraView, CameraError> = camera.resolve(0, TEXEL_HEIGHT);
	assert !empty.ok;
	if (!empty.ok) { assert empty.error == CameraError.EmptyTarget; }

	const noGrid: Camera3D = {
		...camera,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.0, snap: true },
	};
	const gridless: Result<CameraView, CameraError> = noGrid.resolve(TEXEL_WIDTH, TEXEL_HEIGHT);
	assert !gridless.ok;
	if (!gridless.ok) { assert gridless.error == CameraError.BadWorldPerTexel; }

	const noDepth: Camera3D = { ...camera, farPlane: camera.nearPlane };
	const flat: Result<CameraView, CameraError> = noDepth.resolve(TEXEL_WIDTH, TEXEL_HEIGHT);
	assert !flat.ok;
	if (!flat.ok) { assert flat.error == CameraError.EmptyDepthRange; }
}

function perspective(): Camera3D {
	return {
		position: vec3(0.0, 0.0, 0.0),
		yaw: 0.0,
		pitch: 0.0,
		nearPlane: 1.0,
		farPlane: 11.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.5707963267948966 },
	};
}

function resolvedView(camera: Camera3D, width: int32, height: int32): CameraView {
	const result: Result<CameraView, CameraError> = camera.resolve(width, height);
	if (result.ok) { return result.value; }
	unreachable;
}

test "perspective maps finite near and far planes to zero and one" {
	const camera: Camera3D = perspective();
	const view: CameraView = resolvedView(camera, 800, 400);
	const atNear: Vec3 = vec3(0.0, 0.0, -1.0).project(view.viewProj);
	const atFar: Vec3 = vec3(0.0, 0.0, -11.0).project(view.viewProj);
	const middle: Vec3 = vec3(0.0, 0.0, -6.0).project(view.viewProj);
	assert approx(atNear.z, 0.0) && approx(atFar.z, 1.0);
	assert middle.z > 0.5 && middle.z < 1.0;
	assert approx(middle.x, 0.0) && approx(middle.y, 0.0);
	const nearer: Vec3 = vec3(1.0, 0.0, -2.0).project(view.viewProj);
	const farther: Vec3 = vec3(1.0, 0.0, -4.0).project(view.viewProj);
	assert approx(nearer.x, 0.25) && approx(farther.x, 0.125);
}

test "perspective vertical FOV stays fixed while aspect ratio changes" {
	const camera: Camera3D = perspective();
	const wide: CameraView = resolvedView(camera, 800, 400);
	const tall: CameraView = resolvedView(camera, 400, 800);
	const upper: Vec3 = vec3(0.0, 2.0, -2.0);
	assert approx(upper.project(wide.viewProj).y, 1.0);
	assert approx(upper.project(tall.viewProj).y, 1.0);
	const right: Vec3 = vec3(4.0, 0.0, -2.0);
	assert approx(right.project(wide.viewProj).x, 1.0);
	assert approx(right.project(tall.viewProj).x, 4.0);
}

test "perspective project and unproject rays agree through both framebuffer row orders" {
	const camera: Camera3D = {
		...perspective(), position: vec3(3.1, 2.2, 1.3), yaw: 0.4, pitch: 0.2,
	};
	const blit: LowResView = {
		width: 402, height: 202, scale: 3, offsetX: 3.0, offsetY: 3.0,
	};
	const view: CameraView = resolvedView(camera, blit.width, blit.height);
	assert nearVec(view.eye, camera.position);
	assert view.remainderX == 0.0 && view.remainderY == 0.0;
	const center: Vec3 = camera.position + view.basis.forward.scaled(5.0);
	const point: Vec3 = center + view.basis.right.scaled(1.0) + view.basis.up.scaled(0.5);
	const rowOrders: Vec<boolean> = [true, false];
	for (let topLeft of rowOrders) {
		const pixel: Vec3 = view.project(point, blit, topLeft);
		const ray: Ray = view.rayFromScreen(pixel.x, pixel.y, blit, topLeft);
		const toward: Vec3 = (point - camera.position).normalized();
		assert nearVec(ray.direction, toward);
		const along: float32 = (point - ray.origin).dot(ray.direction);
		assert nearVec(ray.pointAt(along), point);
		const nearDepth: float32 = (ray.origin - camera.position).dot(view.basis.forward);
		assert approx(nearDepth, camera.nearPlane);
		const centerPixel: Vec3 = view.project(center, blit, topLeft);
		const centerRay: Ray =
			view.rayFromScreen(centerPixel.x, centerPixel.y, blit, topLeft);
		assert nearVec(centerRay.direction, view.basis.forward);
		assert !nearVec(ray.direction, centerRay.direction);
	}
}

test "perspective refuses unsafe FOV and non-positive near depth" {
	const camera: Camera3D = perspective();
	const badFovs: Vec<float32> = [
		0.0, -0.1, 3.141592653589793, 4.0, (0.0 / 0.0) as float32, (1.0 / 0.0) as float32,
	];
	for (let fov of badFovs) {
		const bad: Camera3D = {
			...camera, projection: { kind: ProjectionKind.Perspective, fovY: fov },
		};
		const result: Result<CameraView, CameraError> = bad.resolve(800, 400);
		assert !result.ok;
		if (!result.ok) { assert result.error == CameraError.BadFov; }
	}
	const badDepths: Vec<float32> = [0.0, -1.0, 11.0, 12.0];
	for (let depth of badDepths) {
		const bad: Camera3D = { ...camera, nearPlane: depth };
		const result: Result<CameraView, CameraError> = bad.resolve(800, 400);
		assert !result.ok;
		if (!result.ok) { assert result.error == CameraError.EmptyDepthRange; }
	}
}

test "camera refuses nonfinite poses and projections that overflow" {
	const camera: Camera3D = perspective();
	const infinite: float32 = (1.0 / 0.0) as float32;
	const badPose: Camera3D = { ...camera, position: vec3(infinite, 0.0, 0.0) };
	const posed: Result<CameraView, CameraError> = badPose.resolve(800, 400);
	assert !posed.ok;
	if (!posed.ok) { assert posed.error == CameraError.NonFinitePose; }
	const badRange: Camera3D = { ...camera, farPlane: infinite };
	const ranged: Result<CameraView, CameraError> = badRange.resolve(800, 400);
	assert !ranged.ok;
	if (!ranged.ok) { assert ranged.error == CameraError.EmptyDepthRange; }
	const overflow: Camera3D = {
		...camera, projection: { kind: ProjectionKind.Perspective, fovY: 1e-40 },
	};
	const projected: Result<CameraView, CameraError> = overflow.resolve(800, 400);
	assert !projected.ok;
	if (!projected.ok) { assert projected.error == CameraError.NonFiniteProjection; }
}

test "finite perspective refuses depth ranges that collapse the far plane" {
	const ranges: Vec<Vec3> = [vec3(1.0, 100000000.0, 0.0), vec3(0.1, 10000000.0, 0.0)];
	for (let range of ranges) {
		const camera: Camera3D = {
			...perspective(), nearPlane: range.x, farPlane: range.y,
		};
		const result: Result<CameraView, CameraError> = camera.resolve(800, 400);
		assert !result.ok;
		if (!result.ok) { assert result.error == CameraError.UnrepresentableDepthRange; }
	}
	const ordinary: Camera3D = { ...perspective(), nearPlane: 1.0, farPlane: 100.0 };
	const result: Result<CameraView, CameraError> = ordinary.resolve(800, 400);
	assert result.ok;
	if (result.ok) {
		const ray: Ray = result.value.rayFromScreen(
			400.0, 200.0,
			{ width: 800, height: 400, scale: 1, offsetX: 0.0, offsetY: 0.0 }, true,
		);
		assert nearVec(ray.direction, vec3(0.0, 0.0, -1.0));
	}
}

test "perspective refuses finite views below the inverse precision boundary" {
	const ranges: Vec<Vec3> = [vec3(1e-12, 1e-10, 0.0), vec3(2e-12, 2e-10, 0.0)];
	for (let range of ranges) {
		const camera: Camera3D = {
			...perspective(), nearPlane: range.x, farPlane: range.y,
		};
		const result: Result<CameraView, CameraError> = camera.resolve(800, 400);
		assert !result.ok;
		if (!result.ok) { assert result.error == CameraError.UnprojectableView; }
	}
}

test "perspective rejects overflowing corner rays without banning a supported large view" {
	const camera: Camera3D = {
		...perspective(), nearPlane: 1e9, farPlane: 1e15,
		projection: { kind: ProjectionKind.Perspective, fovY: 3.1415925 },
	};
	const refused: Result<CameraView, CameraError> = camera.resolve(800, 400);
	assert !refused.ok;
	if (!refused.ok) { assert refused.error == CameraError.UnprojectableView; }
	const supported: Camera3D = {
		...camera, projection: { kind: ProjectionKind.Perspective, fovY: 1.0 },
	};
	const view: CameraView = resolvedView(supported, 800, 400);
	const ray: Ray = view.rayFromScreen(
		0.0, 0.0, { width: 800, height: 400, scale: 1, offsetX: 0.0, offsetY: 0.0 }, true,
	);
	assert approx(ray.direction.lengthSquared(), 1.0);
	assert ray.direction.x < 0.0 && ray.direction.y > 0.0 && ray.direction.z < 0.0;
}

test "a camera from a rolled world matrix keeps its roll in projected pixels" {
	const base: Camera3D = { ...perspective(), position: vec3(0.0, 0.0, 4.0) };
	const world: Mat4 = rotationZ(0.5).multiplyAffine(translation(0.0, 0.0, 4.0));
	const made: Result<Camera3D, CameraError> = Camera3D.fromWorld(world, base);
	assert made.ok;
	if (!made.ok) { return; }
	const view: CameraView = resolvedView(made.value, 320, 240);
	const plain: CameraView = resolvedView(base, 320, 240);
	const mapping: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
	const point: Vec3 = vec3(1.0, 0.0, 0.0);
	const rolled: Vec3 = view.project(point, mapping, true);
	const unrolled: Vec3 = plain.project(point, mapping, true);
	assert Math.abs(rolled.y - unrolled.y) > 8.0;
	assert nearVec(view.eye, vec3(0.0, 0.0, 4.0));
	const ray: Ray = view.rayFromScreen(rolled.x, rolled.y, mapping, true);
	assert (point - ray.origin).normalized().dot(ray.direction) > 0.99999;
}

test "camera world scale is excluded without changing its full orientation" {
	const base: Camera3D = { ...perspective(), position: vec3(0.0, 0.0, 4.0) };
	const rotate: Mat4 = rotationZ(0.5);
	const shift: Mat4 = translation(0.0, 0.0, 4.0);
	const plain: Result<Camera3D, CameraError> =
		Camera3D.fromWorld(rotate.multiplyAffine(shift), base);
	const scaled: Result<Camera3D, CameraError> = Camera3D.fromWorld(
		scaling(2.0, 4.0, 8.0).multiplyAffine(rotate).multiplyAffine(shift), base,
	);
	assert plain.ok && scaled.ok;
	if (!plain.ok || !scaled.ok) { return; }
	const first: CameraView = resolvedView(plain.value, 320, 240);
	const second: CameraView = resolvedView(scaled.value, 320, 240);
	const mapping: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
	for (const point of [vec3(1.0, 0.0, 0.0), vec3(-0.7, 0.5, -2.0)]) {
		const a: Vec3 = first.project(point, mapping, true);
		const b: Vec3 = second.project(point, mapping, true);
		assert Math.abs(a.x - b.x) < 1e-4 && Math.abs(a.y - b.y) < 1e-4;
		assert Math.abs(a.z - b.z) < 1e-5;
	}
}

test "a world camera refuses a later yaw or pitch write instead of silently ignoring it" {
	const made: Result<Camera3D, CameraError> =
		Camera3D.fromWorld(rotationZ(0.2), perspective());
	assert made.ok;
	if (made.ok) {
		for (const angles of [vec3(0.3, 0.0, 0.0), vec3(0.0, -0.4, 0.0)]) {
			const changed: Camera3D = { ...made.value, yaw: angles.x, pitch: angles.y };
			const result: Result<CameraView, CameraError> = changed.resolve(320, 240);
			assert !result.ok;
			if (!result.ok) { assert result.error == CameraError.AmbiguousOrientation; }
		}
	}
}

test "finite extreme world scales do not overflow or underflow camera orientation" {
	for (const scale of [1e-40 as float32, 1e30 as float32]) {
		const world: Mat4 = scaling(scale, scale, scale);
		const made: Result<Camera3D, CameraError> = Camera3D.fromWorld(world, perspective());
		assert made.ok;
		if (made.ok) {
			const view: Result<CameraView, CameraError> = made.value.resolve(320, 240);
			assert view.ok;
			if (view.ok) {
				assert nearVec(view.value.basis.right, vec3(1.0, 0.0, 0.0));
				assert nearVec(view.value.basis.up, vec3(0.0, 1.0, 0.0));
			}
		}
	}
}

test "world cameras reject non-finite, non-affine and degenerate axes" {
	const nonfinite: Vec<Mat4> = [
		{ ...identity(), m41: (0.0 / 0.0) as float32 },
		{ ...identity(), m22: (1.0 / 0.0) as float32 },
	];
	for (const world of nonfinite) {
		const made: Result<Camera3D, CameraError> = Camera3D.fromWorld(world, perspective());
		assert !made.ok;
		if (!made.ok) { assert made.error == CameraError.NonFinitePose; }
	}
	const unsafe: Vec<Mat4> = [
		{ ...identity(), m14: 0.1 }, { ...identity(), m44: 0.0 },
		scaling(1.0, 1.0, 0.0), scaling(1.0, 0.0, 1.0),
		{ ...identity(), m22: 0.0, m23: 1.0 },
	];
	for (const world of unsafe) {
		const made: Result<Camera3D, CameraError> = Camera3D.fromWorld(world, perspective());
		assert !made.ok;
		if (!made.ok) { assert made.error == CameraError.BadWorldPose; }
	}
}

test "explicit camera orientation refuses malformed frames and non-finite positions" {
	const malformed: Vec<CameraBasis> = [
		NO_BASIS,
		{ right: vec3(2.0, 0.0, 0.0), up: vec3(0.0, 1.0, 0.0),
			forward: vec3(0.0, 0.0, -1.0) },
		{ right: vec3(1.0, 0.0, 0.0), up: vec3(0.0, 1.0, 0.0),
			forward: vec3(0.0, 0.0, 1.0) },
		{ right: vec3(1.0, 0.0, 0.0), up: vec3(0.0, 1.0, 0.0),
			forward: vec3(0.0, (0.0 / 0.0) as float32, -1.0) },
		{ right: vec3(1.0, 0.0, 0.0), up: vec3(0.0, 1.0, 0.0),
			forward: vec3(0.01, 0.0, -0.99995) },
		{ right: vec3(1.0, 0.0, 0.0), up: vec3(0.0, 1.0, 0.0),
			forward: vec3(0.0, 0.01, -0.99995) },
	];
	for (const basis of malformed) {
		const camera: Camera3D = { ...perspective(), orientation: basis };
		const view: Result<CameraView, CameraError> = camera.resolve(320, 240);
		assert !view.ok;
		if (!view.ok) { assert view.error == CameraError.BadOrientation; }
	}
	const made: Result<Camera3D, CameraError> =
		Camera3D.fromWorld(identity(), perspective());
	assert made.ok;
	if (made.ok) {
		const camera: Camera3D = {
			...made.value, position: vec3((1.0 / 0.0) as float32, 0.0, 0.0),
		};
		const view: Result<CameraView, CameraError> = camera.resolve(320, 240);
		assert !view.ok;
		if (!view.ok) { assert view.error == CameraError.NonFinitePose; }
	}
}

test "camera world axes refuse numerical collinearity without banning steep valid views" {
	const axes: Vec<Vec3> = [
		vec3(0.37, 0.63, 1.0), vec3(0.13, 0.77, 1.0), vec3(0.71, 0.41, 1.0),
	];
	for (const back of axes) {
		for (const multiplier of [1.0 as float32, 3.0 as float32]) {
			const up: Vec3 = back.scaled(multiplier);
			const world: Mat4 = {
				...identity(), m21: up.x, m22: up.y, m23: up.z,
				m31: back.x, m32: back.y, m33: back.z,
			};
			const made: Result<Camera3D, CameraError> =
				Camera3D.fromWorld(world, perspective());
			assert !made.ok;
			if (!made.ok) { assert made.error == CameraError.BadWorldPose; }
		}
	}
	const near: Mat4 = { ...identity(), m22: 1e-6, m23: 1.0 };
	const refused: Result<Camera3D, CameraError> = Camera3D.fromWorld(near, perspective());
	assert !refused.ok;
	if (!refused.ok) { assert refused.error == CameraError.BadWorldPose; }
	const steep: Mat4 = { ...identity(), m22: 1e-2, m23: 1.0 };
	const made: Result<Camera3D, CameraError> = Camera3D.fromWorld(steep, perspective());
	assert made.ok;
	if (made.ok) {
		const view: Result<CameraView, CameraError> = made.value.resolve(320, 240);
		assert view.ok;
		if (view.ok) {
			assert nearVec(view.value.basis.right, vec3(1.0, 0.0, 0.0));
			assert nearVec(view.value.basis.up, vec3(0.0, 1.0, 0.0));
		}
	}
}

test "a generic near-parallel world pose publishes a resolvable orthogonal frame" {
	const accepted: Mat4 = {
		...identity(), m21: 0.37002, m22: 0.63, m23: 1.0,
		m31: 0.37, m32: 0.63, m33: 1.0,
	};
	const made: Result<Camera3D, CameraError> = Camera3D.fromWorld(accepted, perspective());
	assert made.ok;
	if (!made.ok) { return; }
	const resolved: Result<CameraView, CameraError> = made.value.resolve(320, 240);
	assert resolved.ok;
	if (!resolved.ok) { return; }
	const basis: CameraBasis = resolved.value.basis;
	assert nearVec(basis.right, vec3(0.0, -1.0, 0.63).normalized());
	assert Math.abs(basis.right.lengthSquared() - 1.0) < 1e-4;
	assert Math.abs(basis.up.lengthSquared() - 1.0) < 1e-4;
	assert Math.abs(basis.forward.lengthSquared() - 1.0) < 1e-4;
	assert Math.abs(basis.right.dot(basis.up)) < 1e-4;
	assert Math.abs(basis.right.dot(basis.forward)) < 1e-4;
	assert Math.abs(basis.up.dot(basis.forward)) < 1e-4;
	assert basis.right.cross(basis.up).dot(basis.forward) < -0.9999;
	const refused: Mat4 = { ...accepted, m21: 0.370005 };
	const other: Result<Camera3D, CameraError> = Camera3D.fromWorld(refused, perspective());
	assert !other.ok;
	if (!other.ok) { assert other.error == CameraError.BadWorldPose; }
}

function sameValue<T>(a: T, b: T): boolean { return a === b; }
function differentValue<T>(a: T, b: T): boolean { return a !== b; }

test "two projections are equal when they share the kind and every field of that kind" {
	const lens: CameraProjection = { kind: ProjectionKind.Perspective, fovY: 1.0 };
	const sameLens: CameraProjection = { kind: ProjectionKind.Perspective, fovY: 1.0 };
	const wider: CameraProjection = { kind: ProjectionKind.Perspective, fovY: 2.0 };
	const grid: CameraProjection =
		{ kind: ProjectionKind.Orthographic, worldPerTexel: 0.1, snap: true };
	const sameGrid: CameraProjection =
		{ kind: ProjectionKind.Orthographic, worldPerTexel: 0.1, snap: true };
	const unsnapped: CameraProjection =
		{ kind: ProjectionKind.Orthographic, worldPerTexel: 0.1, snap: false };
	const coarser: CameraProjection =
		{ kind: ProjectionKind.Orthographic, worldPerTexel: 0.2, snap: true };
	assert lens == sameLens && sameLens == lens;
	assert grid == sameGrid;
	assert lens != wider && wider != lens;
	assert grid != unsnapped && grid != coarser;
	assert lens != grid && grid != lens;
}

test "a generic === in another module compares projections by the declared ==" {
	const lens: CameraProjection = { kind: ProjectionKind.Perspective, fovY: 1.0 };
	const sameLens: CameraProjection = { kind: ProjectionKind.Perspective, fovY: 1.0 };
	const wider: CameraProjection = { kind: ProjectionKind.Perspective, fovY: 2.0 };
	const grid: CameraProjection =
		{ kind: ProjectionKind.Orthographic, worldPerTexel: 0.1, snap: false };
	assert sameValue<CameraProjection>(lens, sameLens);
	assert !sameValue<CameraProjection>(lens, wider);
	assert !sameValue<CameraProjection>(lens, grid);
	assert !differentValue<CameraProjection>(lens, sameLens);
	assert differentValue<CameraProjection>(lens, wider);
	assert differentValue<CameraProjection>(grid, lens);
}

test "lookAt aims a camera and a node's +Z at a target in front, behind, above and to the side" {
	const eye: Vec3 = vec3(1.0, 2.0, 3.0);
	const up: Vec3 = vec3(0.0, 1.0, 0.0);
	const offsets: Vec3[] = [
		vec3(0.0, 0.0, -5.0), vec3(0.0, 0.0, 5.0), vec3(0.0, 5.0, 0.0), vec3(0.0, -5.0, 0.0), vec3(5.0, 0.0, 0.0),
	];
	for (const d of offsets) {
		const target: Vec3 = eye + d;
		const toward: Vec3 = d.normalized();
		const basis: CameraBasis = lookAtBasis(eye, target, up);
		assert nearVec(basis.forward, toward);
		assert approx(basis.right.dot(basis.up), 0.0) && approx(basis.right.dot(basis.forward), 0.0);
		assert approx(basis.up.dot(basis.forward), 0.0) && approx(basis.right.lengthSquared(), 1.0);
		assert approx(basis.right.cross(basis.up).dot(basis.forward), -1.0);
		assert nearVec(target * basis.makeCameraMatrix(eye), vec3(0.0, 0.0, 5.0));
		const turned: Mat4 = lookAtRotation(eye, target, up).toMatrix();
		assert nearVec(vec3(0.0, 0.0, 1.0).transformDirection(turned), toward);
	}
}

test "lookAt keeps a level target level, and a target straight above takes Heaps' fallback right axis" {
	const basis: CameraBasis = lookAtBasis(vec3(0.0, 0.0, 0.0), vec3(3.0, 0.0, -4.0), vec3(0.0, 1.0, 0.0));
	assert approx(basis.right.y, 0.0) && basis.up.y > 0.99;
	const above: CameraBasis = lookAtBasis(vec3(0.0, 0.0, 0.0), vec3(0.0, 5.0, 0.0), vec3(0.0, 1.0, 0.0));
	assert nearVec(above.right, vec3(-1.0, 0.0, 0.0)) && nearVec(above.up, vec3(0.0, 0.0, -1.0));
}
