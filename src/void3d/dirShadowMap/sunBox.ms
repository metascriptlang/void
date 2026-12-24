import { Vec3, Mat4, vec3 } from "../../math/math3d";
import { Bounds3D, addPos, empty, isEmpty, fromPoints } from "../bounds";
import { CameraBasis } from "../camera";
import { viewForward, sliceCorners } from "../cascades";

// DirShadowMap.calcShadowBounds widens the box by 1% (bounds.scaleCenter(1.01)).
const BOUNDS_SCALE: float32 = 1.01;
// A flat caster facing the light has no depth extent, and projectionMatrix divides by it.
const MIN_EXTENT: float32 = 0.001;

struct Extent {
	min: float32;
	max: float32;
}

function widened(min: float32, max: float32, scale: float32): Extent {
	const center: float32 = (min + max) * 0.5;
	let half: float32 = (max - min) * 0.5 * scale;
	if (half < MIN_EXTENT * 0.5) { half = MIN_EXTENT * 0.5; }
	return { min: center - half, max: center + half };
}

// The view range shadowBounds fits the box to: the camera's eye, the map's minDist and maxDist,
// and with autoHeightPlanes the casters' world y span.
export struct ShadowRange {
	eye: Vec3;
	minDist: float32;
	maxDist: float32;
	autoHeightPlanes: boolean;
	casterBottom: float32;
	casterTop: float32;
}

const FULL_RANGE: ShadowRange = {
	eye: vec3(0.0, 0.0, 0.0),
	minDist: -1.0,
	maxDist: -1.0,
	autoHeightPlanes: false,
	casterBottom: 0.0,
	casterTop: 0.0,
};

const PARALLEL: float32 = 1e-10;

export function shadowBounds(
	basis: CameraBasis,
	casters: Bounds3D,
	cameraInverse: Mat4,
): Bounds3D {
	return rangedShadowBounds(basis, casters, cameraInverse, FULL_RANGE);
}

export function isFullRange(this range: ShadowRange): boolean {
	return range.minDist < 0.0 && range.maxDist < 0.0 && !range.autoHeightPlanes;
}

function lightPos(ref bounds: Bounds3D, basis: CameraBasis, world: Vec3): void {
	addPos(bounds, world.dot(basis.right), world.dot(basis.up), world.dot(basis.forward));
}

function fullView(basis: CameraBasis, cameraInverse: Mat4): Bounds3D {
	let view: Bounds3D = Bounds3D.empty();
	for (let corner = 0; corner < 8; corner++) {
		const ndc: Vec3 = vec3(
			(corner & 1) == 0 ? -1.0 : 1.0,
			(corner & 2) == 0 ? -1.0 : 1.0,
			(corner & 4) == 0 ? 0.0 : 1.0,
		);
		lightPos(view, basis, ndc.project(cameraInverse));
	}
	return view;
}

// How far along `direction` from `origin` the world plane y = `height` lies: 0 on the plane, -1
// parallel to it.
function distanceToHeight(origin: Vec3, direction: Vec3, height: float32): float32 {
	const along: float32 = direction.y;
	const offset: float32 = height - origin.y;
	if (Math.abs(along) < PARALLEL) {
		return Math.abs(offset) < PARALLEL ? 0.0 : -1.0;
	}
	return offset / along;
}

// A near corner moves out to the casters' top, a far one in to their bottom, along its ray from
// the eye; `dist` is the view distance the corner was asked at, before the camera's clamp.
function heightClipped(
	corner: Vec3,
	range: ShadowRange,
	nearSide: boolean,
	dist: float32,
): Vec3 {
	const direction: Vec3 = (corner - range.eye).normalized();
	const along: float32 = distanceToHeight(
		range.eye, direction, nearSide ? range.casterTop : range.casterBottom);
	const side: float32 = nearSide ? 1.0 : -1.0;
	if (along > 0.0 && along * side > dist * side) {
		return range.eye + direction.scaled(along);
	}
	return corner;
}

function rangedView(basis: CameraBasis, cameraInverse: Mat4, range: ShadowRange): Bounds3D {
	const forward: Vec3 = viewForward(cameraInverse);
	const zNear: float32 = (vec3(0.0, 0.0, 0.0).project(cameraInverse) - range.eye).dot(forward);
	const zFar: float32 = (vec3(0.0, 0.0, 1.0).project(cameraInverse) - range.eye).dot(forward);
	const nearDist: float32 = range.minDist < 0.0 ? zNear : range.minDist;
	const farDist: float32 = range.maxDist < 0.0 ? zFar : range.maxDist;
	const corners: Vec<Vec3> = sliceCorners(cameraInverse, range.eye,
		Math.min(Math.max(nearDist, zNear), zFar) as float32,
		Math.min(Math.max(farDist, zNear), zFar) as float32);
	let view: Bounds3D = Bounds3D.empty();
	for (let i = 0; i < 8; i++) {
		const nearSide: boolean = i < 4;
		const corner: Vec3 = range.autoHeightPlanes ?
			heightClipped(corners[i], range, nearSide, nearSide ? nearDist : farDist) :
			corners[i];
		lightPos(view, basis, corner);
	}
	return view;
}

// The light depth the box's near side moves by so it starts at the casters' top, taken along the
// light from each corner of the box's near face.
function dropToTop(
	basis: CameraBasis,
	minX: float32, maxX: float32, minY: float32, maxY: float32, z: float32,
	top: float32,
): float32 {
	let drop: float32 = 1e9;
	for (const x of [minX, maxX]) {
		for (const y of [minY, maxY]) {
			const world: Vec3 =
				basis.right.scaled(x) + basis.up.scaled(y) + basis.forward.scaled(z);
			const along: float32 = distanceToHeight(world, basis.forward, top);
			if (along < drop) { drop = along; }
		}
	}
	return drop;
}

// calcShadowBounds, Dynamic mode with autoShrink: the casters' near side is kept so a caster
// outside the view still shades what is in it.
// PENDING3D: shadow-range-inverted-empty
export function rangedShadowBounds(
	basis: CameraBasis,
	casters: Bounds3D,
	cameraInverse: Mat4,
	range: ShadowRange,
): Bounds3D {
	if (casters.isEmpty()) { return casters; }
	const view: Bounds3D = range.isFullRange() ?
		fullView(basis, cameraInverse) : rangedView(basis, cameraInverse, range);
	const minX: float32 = casters.min.x > view.min.x ? casters.min.x : view.min.x;
	const maxX: float32 = casters.max.x < view.max.x ? casters.max.x : view.max.x;
	const minY: float32 = casters.min.y > view.min.y ? casters.min.y : view.min.y;
	const maxY: float32 = casters.max.y < view.max.y ? casters.max.y : view.max.y;
	const maxZ: float32 = casters.max.z < view.max.z ? casters.max.z : view.max.z;
	if (minX > maxX || minY > maxY || casters.min.z > maxZ) { return Bounds3D.empty(); }
	const minZ: float32 = range.autoHeightPlanes ?
		casters.min.z +
			dropToTop(basis, minX, maxX, minY, maxY, casters.min.z, range.casterTop) :
		casters.min.z;
	if (minZ > maxZ) { return Bounds3D.empty(); }
	const x: Extent = widened(minX, maxX, BOUNDS_SCALE);
	const y: Extent = widened(minY, maxY, BOUNDS_SCALE);
	const z: Extent = widened(minZ, maxZ, BOUNDS_SCALE);
	return Bounds3D.fromPoints(vec3(x.min, y.min, z.min), vec3(x.max, y.max, z.max));
}

// A cached map fits every static caster, whatever the camera sees this frame.
export function staticShadowBounds(casters: Bounds3D): Bounds3D {
	if (casters.isEmpty()) { return casters; }
	const x: Extent = widened(casters.min.x, casters.max.x, BOUNDS_SCALE);
	const y: Extent = widened(casters.min.y, casters.max.y, BOUNDS_SCALE);
	const z: Extent = widened(casters.min.z, casters.max.z, BOUNDS_SCALE);
	return Bounds3D.fromPoints(vec3(x.min, y.min, z.min), vec3(x.max, y.max, z.max));
}
