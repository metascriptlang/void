import { Mat4, Vec3, Vec4, vec3, vec4 } from "../math/math3d";
import {
	FLOAT32_LIMIT, Wide3, finiteVec, wide, wideCross, wideDot, wideSub,
} from "./colliderMath";

export enum PlaneError {
	NonFinite,
	NonUnitNormal,
	OutOfRange,
	Degenerate,
}

export function signedPlaneDistance(
	plane: Vec4, point: Vec3,
): Result<float64, PlaneError> {
	if (!Number.isFinite(plane.x) || !Number.isFinite(plane.y) || !Number.isFinite(plane.z) ||
		!Number.isFinite(plane.w) || !finiteVec(point)) {
		return Result.err(PlaneError.NonFinite);
	}
	const lengthSquared: float64 = (plane.x as float64) * plane.x +
		(plane.y as float64) * plane.y + (plane.z as float64) * plane.z;
	if (Math.abs(lengthSquared - 1.0) > 0.00001) {
		return Result.err(PlaneError.NonUnitNormal);
	}
	const distance: float64 = (plane.x as float64) * point.x +
		(plane.y as float64) * point.y + (plane.z as float64) * point.z + plane.w;
	return Result.ok(distance);
}

export function projectPointToPlane(
	plane: Vec4, point: Vec3,
): Result<Vec3, PlaneError> {
	const distance: float64 = try signedPlaneDistance(plane, point);
	const x: float64 = (point.x as float64) - distance * plane.x;
	const y: float64 = (point.y as float64) - distance * plane.y;
	const z: float64 = (point.z as float64) - distance * plane.z;
	if (Math.abs(x) > FLOAT32_LIMIT || Math.abs(y) > FLOAT32_LIMIT || Math.abs(z) > FLOAT32_LIMIT) {
		return Result.err(PlaneError.OutOfRange);
	}
	return Result.ok(vec3(x as float32, y as float32, z as float32));
}

function finitePlane(plane: Vec4): boolean {
	return Number.isFinite(plane.x) && Number.isFinite(plane.y) &&
		Number.isFinite(plane.z) && Number.isFinite(plane.w);
}

function wideNormal(plane: Vec4): Wide3 {
	return { x: plane.x as float64, y: plane.y as float64, z: plane.z as float64 };
}

function planeOf(normal: Wide3, offset: float64): Result<Vec4, PlaneError> {
	if (Math.abs(normal.x) > FLOAT32_LIMIT || Math.abs(normal.y) > FLOAT32_LIMIT ||
		Math.abs(normal.z) > FLOAT32_LIMIT || Math.abs(offset) > FLOAT32_LIMIT) {
		return Result.err(PlaneError.OutOfRange);
	}
	return Result.ok(vec4(
		normal.x as float32, normal.y as float32, normal.z as float32, offset as float32,
	));
}

export function planeFromNormalPoint(normal: Vec3, point: Vec3): Result<Vec4, PlaneError> {
	if (!finiteVec(normal) || !finiteVec(point)) { return Result.err(PlaneError.NonFinite); }
	const n: Wide3 = wide(normal);
	if (wideDot(n, n) == 0.0) { return Result.err(PlaneError.Degenerate); }
	return planeOf(n, -wideDot(n, wide(point)));
}

// PENDING3D: plane-degenerate-refused
export function planeFromPoints(
	first: Vec3, second: Vec3, third: Vec3,
): Result<Vec4, PlaneError> {
	if (!finiteVec(first) || !finiteVec(second) || !finiteVec(third)) {
		return Result.err(PlaneError.NonFinite);
	}
	const origin: Wide3 = wide(first);
	const cross: Wide3 = wideCross(wideSub(wide(second), origin), wideSub(wide(third), origin));
	const length: float64 = Math.sqrt(wideDot(cross, cross));
	if (length < 1.0e-10) { return Result.err(PlaneError.Degenerate); }
	const n: Wide3 = { x: cross.x / length, y: cross.y / length, z: cross.z / length };
	return planeOf(n, -wideDot(n, origin));
}

export function normalizePlane(plane: Vec4): Result<Vec4, PlaneError> {
	if (!finitePlane(plane)) { return Result.err(PlaneError.NonFinite); }
	const n: Wide3 = wideNormal(plane);
	const length: float64 = Math.sqrt(wideDot(n, n));
	if (length < 1.0e-10) { return Result.err(PlaneError.Degenerate); }
	return planeOf(
		{ x: n.x / length, y: n.y / length, z: n.z / length },
		(plane.w as float64) / length,
	);
}

export function planeSide(plane: Vec4, point: Vec3): Result<boolean, PlaneError> {
	if (!finitePlane(plane) || !finiteVec(point)) { return Result.err(PlaneError.NonFinite); }
	return Result.ok(wideDot(wideNormal(plane), wide(point)) + (plane.w as float64) >= 0.0);
}

// The matrix that carries a plane through `matrix`: a point p on `plane` lands on the result at
// p * matrix. Shared by every plane of a frustum so the inverse is taken once.
export function planeCarrier(matrix: Mat4): Result<Mat4, PlaneError> {
	const inverse: Mat4 = matrix.inverse();
	const rows: Vec4[] = [
		vec4(inverse.m11, inverse.m12, inverse.m13, inverse.m14),
		vec4(inverse.m21, inverse.m22, inverse.m23, inverse.m24),
		vec4(inverse.m31, inverse.m32, inverse.m33, inverse.m34),
		vec4(inverse.m41, inverse.m42, inverse.m43, inverse.m44),
	];
	let singular = true;
	for (const row of rows) {
		if (!finitePlane(row)) { return Result.err(PlaneError.NonFinite); }
		if (row.x != 0.0 || row.y != 0.0 || row.z != 0.0 || row.w != 0.0) { singular = false; }
	}
	if (singular) { return Result.err(PlaneError.Degenerate); }
	return Result.ok(inverse.transposed());
}

export function transformPlane(plane: Vec4, matrix: Mat4): Result<Vec4, PlaneError> {
	if (!finitePlane(plane)) { return Result.err(PlaneError.NonFinite); }
	const carrier: Mat4 = try planeCarrier(matrix);
	const carried: Vec4 = plane * carrier;
	if (!finitePlane(carried)) { return Result.err(PlaneError.OutOfRange); }
	return Result.ok(carried);
}
