import { Vec3, vec3 } from "../math/math3d";
import {
	DirShadowMap,
	ShadowError,
	ShadowRange,
	DIR_SHADOW_UNIFORM_LENGTH,
	shadowBounds,
	rangedShadowBounds,
} from "../void3d/dirShadowMap";
import { DrawContext } from "../void3d/draw";
import { Bounds3D } from "../void3d/bounds";
import {
	CameraBasis, Camera3D, CameraView, CameraError, ProjectionKind,
} from "../void3d/camera";

// Light space under DOWN: x is world x, y is world -z, z is world -y.
const DOWN: CameraBasis = {
	right: vec3(1.0, 0.0, 0.0),
	up: vec3(0.0, 0.0, -1.0),
	forward: vec3(0.0, -1.0, 0.0),
};

const AHEAD: CameraBasis = {
	right: vec3(1.0, 0.0, 0.0),
	up: vec3(0.0, 1.0, 0.0),
	forward: vec3(0.0, 0.0, -1.0),
};

// tan(fovY / 2) = 0.5 on a 2:1 target: at view distance d the view is d to each side and d / 2
// up and down, from near 1 to far 20.
function viewOf(eye: Vec3, basis: CameraBasis): CameraView {
	const camera: Camera3D = {
		position: eye, yaw: 0.0, pitch: 0.0, orientation: basis,
		nearPlane: 1.0, farPlane: 20.0,
		projection: {
			kind: ProjectionKind.Perspective,
			fovY: (2.0 * Math.atan(0.5)) as float32,
		},
	};
	const view: Result<CameraView, CameraError> = camera.resolve(200, 100);
	if (!view.ok) { unreachable; }
	return view.value;
}

function rangeAt(
	eye: Vec3,
	minDist: float32,
	maxDist: float32,
	heights: boolean,
	bottom: float32,
	top: float32,
): ShadowRange {
	return {
		eye: eye, minDist: minDist, maxDist: maxDist,
		autoHeightPlanes: heights, casterBottom: bottom, casterTop: top,
	};
}

function near(a: float32, b: float32): boolean {
	const d: float32 = a - b;
	return d < 0.001 && d > -0.001;
}

// The box calcShadowBounds gives before its 1% widening, widened here the same way.
function boxIs(
	box: Bounds3D,
	min: Vec3,
	max: Vec3,
): boolean {
	const center: Vec3 = (min + max).scaled(0.5);
	const half: Vec3 = (max - min).scaled(0.5 * 1.01);
	return near(box.min.x, center.x - half.x) && near(box.max.x, center.x + half.x) &&
		near(box.min.y, center.y - half.y) && near(box.max.y, center.y + half.y) &&
		near(box.min.z, center.z - half.z) && near(box.max.z, center.z + half.z);
}

// World x and z in [-50, 50], y in [0, 2].
const GROUND: Bounds3D = Bounds3D.fromPoints(vec3(-50.0, -50.0, -2.0), vec3(50.0, 50.0, 0.0));

test "a new sun map fits the camera's whole range" {
	const context: DrawContext = DrawContext.withUniformCapacity(DIR_SHADOW_UNIFORM_LENGTH);
	const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 64);
	assert map.ok;
	if (!map.ok) { return; }
	assert map.value.minDist == -1.0 && map.value.maxDist == -1.0;
	assert !map.value.autoHeightPlanes;
}

test "the full range gives shadowBounds' box exactly" {
	const eye: Vec3 = vec3(0.0, 1.0, 0.0);
	const view: CameraView = viewOf(eye, AHEAD);
	const full: ShadowRange = rangeAt(eye, -1.0, -1.0, false, 0.0, 0.0);
	const boxes: Vec<Bounds3D> = [
		GROUND,
		Bounds3D.fromPoints(vec3(-3.0, 2.0, -1.5), vec3(4.0, 9.0, 0.5)),
		Bounds3D.fromPoints(vec3(60.0, 0.0, -1.0), vec3(70.0, 1.0, 0.0)),
	];
	for (const casters of boxes) {
		const plain: Bounds3D = shadowBounds(DOWN, casters, view.inverseViewProj);
		const ranged: Bounds3D =
			rangedShadowBounds(DOWN, casters, view.inverseViewProj, full);
		assert plain.min == ranged.min && plain.max == ranged.max;
	}
	assert boxIs(shadowBounds(DOWN, GROUND, view.inverseViewProj),
		vec3(-20.0, 1.0, -2.0), vec3(20.0, 20.0, 0.0));
}

test "minDist and maxDist cut the view the box is fitted to" {
	const eye: Vec3 = vec3(0.0, 1.0, 0.0);
	const inverse = viewOf(eye, AHEAD).inverseViewProj;
	const cut: Bounds3D =
		rangedShadowBounds(DOWN, GROUND, inverse, rangeAt(eye, 4.0, 10.0, false, 0.0, 0.0));
	assert boxIs(cut, vec3(-10.0, 4.0, -2.0), vec3(10.0, 10.0, 0.0));
	const farOnly: Bounds3D =
		rangedShadowBounds(DOWN, GROUND, inverse, rangeAt(eye, -1.0, 10.0, false, 0.0, 0.0));
	assert boxIs(farOnly, vec3(-10.0, 1.0, -2.0), vec3(10.0, 10.0, 0.0));
	const nearOnly: Bounds3D =
		rangedShadowBounds(DOWN, GROUND, inverse, rangeAt(eye, 4.0, -1.0, false, 0.0, 0.0));
	assert boxIs(nearOnly, vec3(-20.0, 4.0, -2.0), vec3(20.0, 20.0, 0.0));
}

test "minDist and maxDist outside the camera's planes clamp to them" {
	const eye: Vec3 = vec3(0.0, 1.0, 0.0);
	const inverse = viewOf(eye, AHEAD).inverseViewProj;
	const wide: Bounds3D =
		rangedShadowBounds(DOWN, GROUND, inverse, rangeAt(eye, 0.5, 30.0, false, 0.0, 0.0));
	assert boxIs(wide, vec3(-20.0, 1.0, -2.0), vec3(20.0, 20.0, 0.0));
}

test "maxDist short of every caster leaves no box" {
	const eye: Vec3 = vec3(0.0, 10.0, 0.0);
	const inverse = viewOf(eye, DOWN).inverseViewProj;
	assert rangedShadowBounds(DOWN, GROUND, inverse, rangeAt(eye, -1.0, 7.0, false, 0.0, 0.0))
		.isEmpty();
	const reaching: Bounds3D =
		rangedShadowBounds(DOWN, GROUND, inverse, rangeAt(eye, -1.0, 9.0, false, 0.0, 0.0));
	assert boxIs(reaching, vec3(-9.0, -4.5, -2.0), vec3(9.0, 4.5, -1.0));
}

// A view 10 above the ground looking down: the near corners at distance 1 move out along their
// rays to y = 2 (12 along, ending at x 8, z 4), the far corners at 20 in to y = 0 (15 along,
// ending at x 10, z 5).
test "autoHeightPlanes fits a downward view between the casters' top and bottom" {
	const eye: Vec3 = vec3(0.0, 10.0, 0.0);
	const inverse = viewOf(eye, DOWN).inverseViewProj;
	assert boxIs(shadowBounds(DOWN, GROUND, inverse),
		vec3(-20.0, -10.0, -2.0), vec3(20.0, 10.0, 0.0));
	const fitted: Bounds3D =
		rangedShadowBounds(DOWN, GROUND, inverse, rangeAt(eye, -1.0, -1.0, true, 0.0, 2.0));
	assert boxIs(fitted, vec3(-10.0, -5.0, -2.0), vec3(10.0, 5.0, 0.0));
	const deeper: Bounds3D = Bounds3D.fromPoints(vec3(-50.0, -50.0, -3.0), vec3(50.0, 50.0, 0.0));
	const dropped: Bounds3D =
		rangedShadowBounds(DOWN, deeper, inverse, rangeAt(eye, -1.0, -1.0, true, 0.0, 2.0));
	assert boxIs(dropped, vec3(-10.0, -5.0, -2.0), vec3(10.0, 5.0, 0.0));
	const kept: Bounds3D =
		rangedShadowBounds(DOWN, deeper, inverse, rangeAt(eye, -1.0, -1.0, false, 0.0, 2.0));
	assert boxIs(kept, vec3(-20.0, -10.0, -3.0), vec3(20.0, 10.0, 0.0));
}

// maxDist 9 ends its far corners at y = 1, short of the bottom plane, so they stay.
test "autoHeightPlanes leaves a corner the range already keeps inside the casters' span" {
	const eye: Vec3 = vec3(0.0, 10.0, 0.0);
	const inverse = viewOf(eye, DOWN).inverseViewProj;
	const short: Bounds3D =
		rangedShadowBounds(DOWN, GROUND, inverse, rangeAt(eye, -1.0, 9.0, true, 0.0, 2.0));
	assert boxIs(short, vec3(-9.0, -4.5, -2.0), vec3(9.0, 4.5, -1.0));
}
