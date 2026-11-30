import { Mat4, Vec3, Vec4, vec3, vec4 } from "../math/math3d";
import { Bounds3D } from "./bounds";
import { Sphere3D } from "./sphere";
import { finiteVec } from "./colliderMath";
import { OrientedBounds3D, OrientedBoundsError, validateOrientedBounds } from "./orientedBounds";
import { PlaneError, normalizePlane, planeCarrier } from "./plane";

export struct Frustum3D {
	left: Vec4;
	right: Vec4;
	bottom: Vec4;
	top: Vec4;
	nearPlane: Vec4;
	farPlane: Vec4;
}

export function fromMatrix(this typeof Frustum3D, m: Mat4): Frustum3D {
	return {
		left: vec4(m.m14 + m.m11, m.m24 + m.m21, m.m34 + m.m31, m.m44 + m.m41),
		right: vec4(m.m14 - m.m11, m.m24 - m.m21, m.m34 - m.m31, m.m44 - m.m41),
		bottom: vec4(m.m14 + m.m12, m.m24 + m.m22, m.m34 + m.m32, m.m44 + m.m42),
		top: vec4(m.m14 - m.m12, m.m24 - m.m22, m.m34 - m.m32, m.m44 - m.m42),
		nearPlane: vec4(m.m13, m.m23, m.m33, m.m43),
		farPlane: vec4(m.m14 - m.m13, m.m24 - m.m23, m.m34 - m.m33, m.m44 - m.m43),
	};
}

function planeDistance(plane: Vec4, point: Vec3): float64 {
	return (plane.x as float64) * (point.x as float64) +
		(plane.y as float64) * (point.y as float64) +
		(plane.z as float64) * (point.z as float64) + (plane.w as float64);
}

function outsidePlane(plane: Vec4, point: Vec3): boolean {
	return planeDistance(plane, point) < 0.0;
}

export function containsPoint(this frustum: Frustum3D, point: Vec3): boolean {
	return !outsidePlane(frustum.left, point) && !outsidePlane(frustum.right, point) &&
		!outsidePlane(frustum.bottom, point) && !outsidePlane(frustum.top, point) &&
		!outsidePlane(frustum.nearPlane, point) && !outsidePlane(frustum.farPlane, point);
}

function sphereOutsidePlane(plane: Vec4, center: Vec3, radius: float64): boolean {
	const nx: float64 = plane.x as float64;
	const ny: float64 = plane.y as float64;
	const nz: float64 = plane.z as float64;
	const normalLength: float64 = Math.sqrt(nx * nx + ny * ny + nz * nz);
	return planeDistance(plane, center) < -radius * normalLength;
}

export function intersectsSphere(this frustum: Frustum3D, center: Vec3, radius: float32): boolean {
	const r: float64 = radius as float64;
	return !sphereOutsidePlane(frustum.left, center, r) &&
		!sphereOutsidePlane(frustum.right, center, r) &&
		!sphereOutsidePlane(frustum.bottom, center, r) &&
		!sphereOutsidePlane(frustum.top, center, r) &&
		!sphereOutsidePlane(frustum.nearPlane, center, r) &&
		!sphereOutsidePlane(frustum.farPlane, center, r);
}

function absolute(value: float32): float32 {
	return value < 0.0 ? -value : value;
}

function intersectsPlane(plane: Vec4, center: Vec3, half: Vec3, world: Mat4): boolean {
	const radius: float32 =
		absolute(plane.x * world.m11 + plane.y * world.m12 + plane.z * world.m13) * half.x +
		absolute(plane.x * world.m21 + plane.y * world.m22 + plane.z * world.m23) * half.y +
		absolute(plane.x * world.m31 + plane.y * world.m32 + plane.z * world.m33) * half.z;
	const distance: float32 =
		plane.x * center.x + plane.y * center.y + plane.z * center.z + plane.w;
	return distance + radius >= 0.0;
}

export function intersectsBounds(this frustum: Frustum3D, bounds: Bounds3D, world: Mat4): boolean {
	if (bounds.isEmpty()) { return true; }
	const center: Vec3 = bounds.center() * world;
	const half: Vec3 = (bounds.max - bounds.min).scaled(0.5);
	return intersectsPlane(frustum.left, center, half, world) &&
		intersectsPlane(frustum.right, center, half, world) &&
		intersectsPlane(frustum.bottom, center, half, world) &&
		intersectsPlane(frustum.top, center, half, world) &&
		intersectsPlane(frustum.nearPlane, center, half, world) &&
		intersectsPlane(frustum.farPlane, center, half, world);
}

function normalDot(plane: Vec4, axis: Vec3): float64 {
	return (plane.x as float64) * (axis.x as float64) +
		(plane.y as float64) * (axis.y as float64) + (plane.z as float64) * (axis.z as float64);
}

function orientedInsidePlane(plane: Vec4, bounds: OrientedBounds3D): boolean {
	const radius: float64 = Math.abs(normalDot(plane, bounds.axisX)) * bounds.halfSize.x +
		Math.abs(normalDot(plane, bounds.axisY)) * bounds.halfSize.y +
		Math.abs(normalDot(plane, bounds.axisZ)) * bounds.halfSize.z;
	return planeDistance(plane, bounds.center) + radius >= 0.0;
}

export function intersectsOrientedBounds(
	this frustum: Frustum3D, bounds: OrientedBounds3D,
): Result<boolean, OrientedBoundsError> {
	const _valid: int32 = try validateOrientedBounds(bounds);
	return Result.ok(orientedInsidePlane(frustum.left, bounds) &&
		orientedInsidePlane(frustum.right, bounds) &&
		orientedInsidePlane(frustum.top, bounds) &&
		orientedInsidePlane(frustum.bottom, bounds) &&
		orientedInsidePlane(frustum.nearPlane, bounds) &&
		orientedInsidePlane(frustum.farPlane, bounds));
}

// The frustum carried through `matrix`, each plane normalized.
export function transformed(
	this frustum: Frustum3D, matrix: Mat4,
): Result<Frustum3D, PlaneError> {
	const carrier: Mat4 = try planeCarrier(matrix);
	return Result.ok({
		left: try normalizePlane(frustum.left * carrier),
		right: try normalizePlane(frustum.right * carrier),
		bottom: try normalizePlane(frustum.bottom * carrier),
		top: try normalizePlane(frustum.top * carrier),
		nearPlane: try normalizePlane(frustum.nearPlane * carrier),
		farPlane: try normalizePlane(frustum.farPlane * carrier),
	});
}

export enum FrustumContainment {
	Outside,
	Intersects,
	Inside,
}

function cornerDistance(plane: Vec4, bounds: Bounds3D, towardNormal: boolean): float64 {
	const x: float32 = (plane.x > 0.0) == towardNormal ? bounds.max.x : bounds.min.x;
	const y: float32 = (plane.y > 0.0) == towardNormal ? bounds.max.y : bounds.min.y;
	const z: float32 = (plane.z > 0.0) == towardNormal ? bounds.max.z : bounds.min.z;
	return planeDistance(plane, vec3(x, y, z));
}

function planeContainment(plane: Vec4, bounds: Bounds3D): FrustumContainment {
	if (cornerDistance(plane, bounds, true) < 0.0) { return FrustumContainment.Outside; }
	if (cornerDistance(plane, bounds, false) < 0.0) { return FrustumContainment.Intersects; }
	return FrustumContainment.Inside;
}

// Where an axis-aligned box in the frustum's space lies; `checkNearFar` false ignores the depth
// planes. An empty box is outside.
export function containment(
	this frustum: Frustum3D, bounds: Bounds3D, checkNearFar: boolean,
): FrustumContainment {
	if (bounds.isEmpty()) { return FrustumContainment.Outside; }
	const planes: Vec4[] = checkNearFar
		? [
			frustum.left, frustum.right, frustum.bottom, frustum.top,
			frustum.nearPlane, frustum.farPlane,
		]
		: [frustum.left, frustum.right, frustum.bottom, frustum.top];
	let result: FrustumContainment = FrustumContainment.Inside;
	for (const plane of planes) {
		const side: FrustumContainment = planeContainment(plane, bounds);
		if (side == FrustumContainment.Outside) { return side; }
		if (side == FrustumContainment.Intersects) { result = side; }
	}
	return result;
}

export enum ColliderShape {
	Sphere,
	Box,
	OrientedBox,
}

export enum CullingColliderError {
	NonFinite,
	NegativeRadius,
	EmptyBox,
	OrientedBounds,
}

// h3d.scene.Object.cullingCollider (Object.hx:165) in world space: the shape a draw item is culled
// by in place of its mesh bounds. Collider.inFrustum, Collider.hx:11, over the shapes that have a
// frustum test here: Sphere.inFrustum (hasSphere), Bounds.inFrustum (hasBounds, Bounds.hx:21-25)
// and Frustum.hasOrientedBounds.
export struct CullingCollider = match (shape: ColliderShape) {
	ColliderShape.Sphere => { sphere: Sphere3D },
	ColliderShape.Box => { box: Bounds3D },
	ColliderShape.OrientedBox => { oriented: OrientedBounds3D },
};

export function validateCullingCollider(
	collider: CullingCollider,
): Result<int32, CullingColliderError> {
	return match (collider.shape) {
		ColliderShape.Sphere => {
			if (!finiteVec(collider.sphere.center) || !Number.isFinite(collider.sphere.radius)) {
				return Result.err(CullingColliderError.NonFinite);
			}
			if (collider.sphere.radius < 0.0) { return Result.err(CullingColliderError.NegativeRadius); }
			return Result.ok(0);
		},
		ColliderShape.Box => {
			if (!finiteVec(collider.box.min) || !finiteVec(collider.box.max)) {
				return Result.err(CullingColliderError.NonFinite);
			}
			if (collider.box.isEmpty()) { return Result.err(CullingColliderError.EmptyBox); }
			return Result.ok(0);
		},
		ColliderShape.OrientedBox => {
			if (!validateOrientedBounds(collider.oriented).ok) {
				return Result.err(CullingColliderError.OrientedBounds);
			}
			return Result.ok(0);
		},
	};
}

export function inFrustum(this collider: CullingCollider, frustum: Frustum3D): boolean {
	return match (collider.shape) {
		ColliderShape.Sphere => frustum.intersectsSphere(collider.sphere.center, collider.sphere.radius),
		ColliderShape.Box => frustum.containment(collider.box, true) != FrustumContainment.Outside,
		ColliderShape.OrientedBox => {
			const inside = frustum.intersectsOrientedBounds(collider.oriented);
			if (!inside.ok) {
				console.log("void3d: a culling collider's oriented box is invalid; setCullingCollider refuses it");
				unreachable;
			}
			inside.value
		},
	};
}
