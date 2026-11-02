// Port of h3d.col.Ray: an origin and a unit direction.

import { Vec3, Vec4, Mat4, vec3, vec4 } from "../math/math3d";
import { FLOAT32_LIMIT, finiteVec } from "./colliderMath";

export struct Ray {
	origin: Vec3;
	direction: Vec3;
}

export function fromPoints(this typeof Ray, from: Vec3, to: Vec3): Ray {
	return { origin: from, direction: (to - from).normalized() };
}

// h3d.col.Ray.transform: the origin as a point, the direction as a vector, renormalized.
export function transformed(this ray: Ray, matrix: Mat4): Ray {
	return {
		origin: ray.origin * matrix,
		direction: ray.direction.transformDirection(matrix).normalized(),
	};
}

export function pointAt(this ray: Ray, distance: float32): Vec3 {
	return ray.origin + ray.direction.scaled(distance);
}

export enum RayPlaneError {
	NonFinite,
	OutOfRange,
}

export function linePlaneIntersection(
	this ray: Ray,
	plane: Vec4,
): Result<Vec3 | null, RayPlaneError> {
	if (!finiteVec(ray.origin) || !finiteVec(ray.direction) ||
		!Number.isFinite(plane.x) || !Number.isFinite(plane.y) ||
		!Number.isFinite(plane.z) || !Number.isFinite(plane.w)) {
		return Result.err(RayPlaneError.NonFinite);
	}
	const denominator: float64 =
		(ray.direction.x as float64) * (plane.x as float64) +
		(ray.direction.y as float64) * (plane.y as float64) +
		(ray.direction.z as float64) * (plane.z as float64);
	const offset: float64 = -(plane.w as float64) - (
		(ray.origin.x as float64) * (plane.x as float64) +
		(ray.origin.y as float64) * (plane.y as float64) +
		(ray.origin.z as float64) * (plane.z as float64)
	);
	if (Math.abs(denominator) < 1.0e-10) {
		const hit: Vec3 | null = Math.abs(offset) < 1.0e-10 ? ray.origin : null;
		return Result.ok(hit);
	}
	const distance: float64 = offset / denominator;
	const x: float64 = (ray.origin.x as float64) + (ray.direction.x as float64) * distance;
	const y: float64 = (ray.origin.y as float64) + (ray.direction.y as float64) * distance;
	const z: float64 = (ray.origin.z as float64) + (ray.direction.z as float64) * distance;
	if (Math.abs(x) > FLOAT32_LIMIT || Math.abs(y) > FLOAT32_LIMIT || Math.abs(z) > FLOAT32_LIMIT) {
		return Result.err(RayPlaneError.OutOfRange);
	}
	const hit: Vec3 | null = vec3(x as float32, y as float32, z as float32);
	return Result.ok(hit);
}

struct Reach {
	near: float64;
	far: float64;
}

// One clip-space half-space `start + t * step >= 0` narrows the reach along the ray.
function bounded(reach: Reach, start: float64, step: float64): Reach {
	if (step == 0.0) { return start < 0.0 ? { near: 1.0, far: 0.0 } : reach; }
	const crossing: float64 = -start / step;
	if (step > 0.0) { return { near: Math.max(reach.near, crossing), far: reach.far }; }
	return { near: reach.near, far: Math.min(reach.far, crossing) };
}

// Whether the ray, from its origin onward, passes through the view volume of `viewProj`
// (-w <= x, y <= w and 0 <= z <= w in clip space). Clipping before the divide by w keeps a ray
// that starts behind the eye, or runs along a face, on the correct side.
// PENDING3D: ray-frustum-clip-before-divide
export function collideFrustum(this ray: Ray, viewProj: Mat4): boolean {
	const start: Vec4 = vec4(ray.origin.x, ray.origin.y, ray.origin.z, 1.0) * viewProj;
	const step: Vec4 =
		vec4(ray.direction.x, ray.direction.y, ray.direction.z, 0.0) * viewProj;
	let reach: Reach = { near: 0.0, far: Number.POSITIVE_INFINITY };
	reach = bounded(reach, (start.w as float64) + start.x, (step.w as float64) + step.x);
	reach = bounded(reach, (start.w as float64) - start.x, (step.w as float64) - step.x);
	reach = bounded(reach, (start.w as float64) + start.y, (step.w as float64) + step.y);
	reach = bounded(reach, (start.w as float64) - start.y, (step.w as float64) - step.y);
	reach = bounded(reach, start.z as float64, step.z as float64);
	reach = bounded(reach, (start.w as float64) - start.z, (step.w as float64) - step.z);
	return reach.near <= reach.far;
}
