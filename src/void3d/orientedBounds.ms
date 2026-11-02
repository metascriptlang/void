import { Mat4, Vec3, vec3 } from "../math/math3d";
import { FLOAT32_LIMIT, finiteVec } from "./colliderMath";
import { Ray } from "./ray";
import { Sphere3D } from "./sphere";

export struct OrientedBounds3D {
	center: Vec3;
	axisX: Vec3;
	axisY: Vec3;
	axisZ: Vec3;
	halfSize: Vec3;
}

export enum OrientedBoundsError {
	NonFinite,
	NegativeHalfSize,
	NonOrthonormalAxes,
	ZeroScale,
	OutOfRange,
}

function finiteBounds(b: OrientedBounds3D): boolean {
	return finiteVec(b.center) && finiteVec(b.axisX) && finiteVec(b.axisY) &&
		finiteVec(b.axisZ) && finiteVec(b.halfSize);
}

function wideDot(a: Vec3, b: Vec3): float64 {
	return (a.x as float64) * b.x + (a.y as float64) * b.y + (a.z as float64) * b.z;
}

function orthonormal(b: OrientedBounds3D): boolean {
	const tolerance: float64 = 0.00001;
	return Math.abs(wideDot(b.axisX, b.axisX) - 1) <= tolerance &&
		Math.abs(wideDot(b.axisY, b.axisY) - 1) <= tolerance &&
		Math.abs(wideDot(b.axisZ, b.axisZ) - 1) <= tolerance &&
		Math.abs(wideDot(b.axisX, b.axisY)) <= tolerance &&
		Math.abs(wideDot(b.axisX, b.axisZ)) <= tolerance &&
		Math.abs(wideDot(b.axisY, b.axisZ)) <= tolerance;
}

export function validateOrientedBounds(b: OrientedBounds3D): Result<int32, OrientedBoundsError> {
	if (!finiteBounds(b)) { return Result.err(OrientedBoundsError.NonFinite); }
	if (b.halfSize.x < 0 || b.halfSize.y < 0 || b.halfSize.z < 0) {
		return Result.err(OrientedBoundsError.NegativeHalfSize);
	}
	if (!orthonormal(b)) { return Result.err(OrientedBoundsError.NonOrthonormalAxes); }
	return Result.ok(0);
}

export function overlapsOrientedBounds(
	a: OrientedBounds3D, b: OrientedBounds3D,
): Result<boolean, OrientedBoundsError> {
	if (!finiteBounds(a) || !finiteBounds(b)) { return Result.err(OrientedBoundsError.NonFinite); }
	if (a.halfSize.x < 0 || a.halfSize.y < 0 || a.halfSize.z < 0 ||
		b.halfSize.x < 0 || b.halfSize.y < 0 || b.halfSize.z < 0) {
		return Result.err(OrientedBoundsError.NegativeHalfSize);
	}
	if (!orthonormal(a) || !orthonormal(b)) {
		return Result.err(OrientedBoundsError.NonOrthonormalAxes);
	}
	const r00: float64 = wideDot(a.axisX, b.axisX);
	const r01: float64 = wideDot(a.axisX, b.axisY);
	const r02: float64 = wideDot(a.axisX, b.axisZ);
	const r10: float64 = wideDot(a.axisY, b.axisX);
	const r11: float64 = wideDot(a.axisY, b.axisY);
	const r12: float64 = wideDot(a.axisY, b.axisZ);
	const r20: float64 = wideDot(a.axisZ, b.axisX);
	const r21: float64 = wideDot(a.axisZ, b.axisY);
	const r22: float64 = wideDot(a.axisZ, b.axisZ);
	const dx: float64 = (b.center.x as float64) - a.center.x;
	const dy: float64 = (b.center.y as float64) - a.center.y;
	const dz: float64 = (b.center.z as float64) - a.center.z;
	const tx: float64 = dx * a.axisX.x + dy * a.axisX.y + dz * a.axisX.z;
	const ty: float64 = dx * a.axisY.x + dy * a.axisY.y + dz * a.axisY.z;
	const tz: float64 = dx * a.axisZ.x + dy * a.axisZ.y + dz * a.axisZ.z;
	const epsilon: float64 = 1.0e-10;
	const abs00: float64 = Math.abs(r00) + epsilon;
	const abs01: float64 = Math.abs(r01) + epsilon;
	const abs02: float64 = Math.abs(r02) + epsilon;
	const abs10: float64 = Math.abs(r10) + epsilon;
	const abs11: float64 = Math.abs(r11) + epsilon;
	const abs12: float64 = Math.abs(r12) + epsilon;
	const abs20: float64 = Math.abs(r20) + epsilon;
	const abs21: float64 = Math.abs(r21) + epsilon;
	const abs22: float64 = Math.abs(r22) + epsilon;
	let radiusA: float64 = a.halfSize.x;
	let radiusB: float64 = b.halfSize.x * abs00 + b.halfSize.y * abs01 + b.halfSize.z * abs02;
	if (Math.abs(tx) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.y;
	radiusB = b.halfSize.x * abs10 + b.halfSize.y * abs11 + b.halfSize.z * abs12;
	if (Math.abs(ty) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.z;
	radiusB = b.halfSize.x * abs20 + b.halfSize.y * abs21 + b.halfSize.z * abs22;
	if (Math.abs(tz) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.x * abs00 + a.halfSize.y * abs10 + a.halfSize.z * abs20;
	radiusB = b.halfSize.x;
	if (Math.abs(tx * r00 + ty * r10 + tz * r20) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.x * abs01 + a.halfSize.y * abs11 + a.halfSize.z * abs21;
	radiusB = b.halfSize.y;
	if (Math.abs(tx * r01 + ty * r11 + tz * r21) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.x * abs02 + a.halfSize.y * abs12 + a.halfSize.z * abs22;
	radiusB = b.halfSize.z;
	if (Math.abs(tx * r02 + ty * r12 + tz * r22) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.y * abs20 + a.halfSize.z * abs10;
	radiusB = b.halfSize.y * abs02 + b.halfSize.z * abs01;
	if (Math.abs(tz * r10 - ty * r20) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.y * abs21 + a.halfSize.z * abs11;
	radiusB = b.halfSize.x * abs02 + b.halfSize.z * abs00;
	if (Math.abs(tz * r11 - ty * r21) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.y * abs22 + a.halfSize.z * abs12;
	radiusB = b.halfSize.x * abs01 + b.halfSize.y * abs00;
	if (Math.abs(tz * r12 - ty * r22) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.x * abs20 + a.halfSize.z * abs00;
	radiusB = b.halfSize.y * abs12 + b.halfSize.z * abs11;
	if (Math.abs(tx * r20 - tz * r00) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.x * abs21 + a.halfSize.z * abs01;
	radiusB = b.halfSize.x * abs12 + b.halfSize.z * abs10;
	if (Math.abs(tx * r21 - tz * r01) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.x * abs22 + a.halfSize.z * abs02;
	radiusB = b.halfSize.x * abs11 + b.halfSize.y * abs10;
	if (Math.abs(tx * r22 - tz * r02) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.x * abs10 + a.halfSize.y * abs00;
	radiusB = b.halfSize.y * abs22 + b.halfSize.z * abs21;
	if (Math.abs(ty * r00 - tx * r10) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.x * abs11 + a.halfSize.y * abs01;
	radiusB = b.halfSize.x * abs22 + b.halfSize.z * abs20;
	if (Math.abs(ty * r01 - tx * r11) > radiusA + radiusB) { return Result.ok(false); }
	radiusA = a.halfSize.x * abs12 + a.halfSize.y * abs02;
	radiusB = b.halfSize.x * abs21 + b.halfSize.y * abs20;
	if (Math.abs(ty * r02 - tx * r12) > radiusA + radiusB) { return Result.ok(false); }
	return Result.ok(true);
}

// The unit box placed by `matrix`: its rows' lengths are the box's size and their directions its
// axes. A mirroring matrix keeps positive half sizes; the box is the same set of points.
// PENDING3D: obb-mirrored-half-size
export function fromMatrix(
	this typeof OrientedBounds3D, matrix: Mat4,
): Result<OrientedBounds3D, OrientedBoundsError> {
	const x: Vec3 = vec3(matrix.m11, matrix.m12, matrix.m13);
	const y: Vec3 = vec3(matrix.m21, matrix.m22, matrix.m23);
	const z: Vec3 = vec3(matrix.m31, matrix.m32, matrix.m33);
	const center: Vec3 = vec3(matrix.m41, matrix.m42, matrix.m43);
	if (!finiteVec(x) || !finiteVec(y) || !finiteVec(z) || !finiteVec(center)) {
		return Result.err(OrientedBoundsError.NonFinite);
	}
	const lengthX: float64 = Math.sqrt(wideDot(x, x));
	const lengthY: float64 = Math.sqrt(wideDot(y, y));
	const lengthZ: float64 = Math.sqrt(wideDot(z, z));
	if (lengthX == 0.0 || lengthY == 0.0 || lengthZ == 0.0) {
		return Result.err(OrientedBoundsError.ZeroScale);
	}
	const bounds: OrientedBounds3D = {
		center: center,
		axisX: unitAxis(x, lengthX),
		axisY: unitAxis(y, lengthY),
		axisZ: unitAxis(z, lengthZ),
		halfSize: vec3(
			(lengthX * 0.5) as float32, (lengthY * 0.5) as float32, (lengthZ * 0.5) as float32,
		),
	};
	const _valid: int32 = try validateOrientedBounds(bounds);
	return Result.ok(bounds);
}

function unitAxis(axis: Vec3, length: float64): Vec3 {
	return vec3(
		((axis.x as float64) / length) as float32,
		((axis.y as float64) / length) as float32,
		((axis.z as float64) / length) as float32,
	);
}

struct Local {
	x: float64;
	y: float64;
	z: float64;
}

function intoBox(b: OrientedBounds3D, x: float64, y: float64, z: float64): Local {
	return {
		x: x * b.axisX.x + y * b.axisX.y + z * b.axisX.z,
		y: x * b.axisY.x + y * b.axisY.y + z * b.axisY.z,
		z: x * b.axisZ.x + y * b.axisZ.y + z * b.axisZ.z,
	};
}

function localPoint(b: OrientedBounds3D, point: Vec3): Local {
	return intoBox(b,
		(point.x as float64) - b.center.x,
		(point.y as float64) - b.center.y,
		(point.z as float64) - b.center.z);
}

const PARALLEL: float64 = 1.0e-10;

struct Span {
	near: float64;
	far: float64;
}

// One slab of the box narrows [near, far]; a ray parallel to it keeps the span when its origin
// lies between the two faces and empties it otherwise.
function slab(span: Span, origin: float64, direction: float64, half: float64): Span {
	if (Math.abs(direction) < PARALLEL) {
		if (origin < -half || origin > half) { return { near: 1.0, far: 0.0 }; }
		return span;
	}
	let entry: float64 = (-half - origin) / direction;
	let exit: float64 = (half - origin) / direction;
	if (entry > exit) {
		const swap: float64 = entry;
		entry = exit;
		exit = swap;
	}
	return { near: Math.max(span.near, entry), far: Math.min(span.far, exit) };
}

// The distance along the ray to where it enters the box, 0 when its origin is inside, or -1.
export function rayIntersection(
	this b: OrientedBounds3D, ray: Ray,
): Result<float32, OrientedBoundsError> {
	const _valid: int32 = try validateOrientedBounds(b);
	if (!finiteVec(ray.origin) || !finiteVec(ray.direction)) {
		return Result.err(OrientedBoundsError.NonFinite);
	}
	const origin: Local = localPoint(b, ray.origin);
	const direction: Local = intoBox(b, ray.direction.x, ray.direction.y, ray.direction.z);
	let span: Span = { near: 0.0, far: Number.POSITIVE_INFINITY };
	span = slab(span, origin.x, direction.x, b.halfSize.x);
	span = slab(span, origin.y, direction.y, b.halfSize.y);
	span = slab(span, origin.z, direction.z, b.halfSize.z);
	if (span.near > span.far) { return Result.ok(-1.0); }
	if (span.near > FLOAT32_LIMIT) { return Result.err(OrientedBoundsError.OutOfRange); }
	return Result.ok(span.near as float32);
}

// A point on a face counts as inside, within 1e-10 of it.
export function contains(
	this b: OrientedBounds3D, point: Vec3,
): Result<boolean, OrientedBoundsError> {
	const _valid: int32 = try validateOrientedBounds(b);
	if (!finiteVec(point)) { return Result.err(OrientedBoundsError.NonFinite); }
	const local: Local = localPoint(b, point);
	return Result.ok(
		(b.halfSize.x as float64) - Math.abs(local.x) > -PARALLEL &&
		(b.halfSize.y as float64) - Math.abs(local.y) > -PARALLEL &&
		(b.halfSize.z as float64) - Math.abs(local.z) > -PARALLEL,
	);
}

function clampWide(value: float64, half: float64): float64 {
	if (value < -half) { return -half; }
	if (value > half) { return half; }
	return value;
}

function closestWide(b: OrientedBounds3D, point: Vec3): Local {
	const local: Local = localPoint(b, point);
	const x: float64 = clampWide(local.x, b.halfSize.x);
	const y: float64 = clampWide(local.y, b.halfSize.y);
	const z: float64 = clampWide(local.z, b.halfSize.z);
	return {
		x: (b.center.x as float64) + x * b.axisX.x + y * b.axisY.x + z * b.axisZ.x,
		y: (b.center.y as float64) + x * b.axisX.y + y * b.axisY.y + z * b.axisZ.y,
		z: (b.center.z as float64) + x * b.axisX.z + y * b.axisY.z + z * b.axisZ.z,
	};
}

// The point of the box nearest `point`: `point` itself when it is inside.
export function closestPoint(
	this b: OrientedBounds3D, point: Vec3,
): Result<Vec3, OrientedBoundsError> {
	const _valid: int32 = try validateOrientedBounds(b);
	if (!finiteVec(point)) { return Result.err(OrientedBoundsError.NonFinite); }
	const nearest: Local = closestWide(b, point);
	if (Math.abs(nearest.x) > FLOAT32_LIMIT || Math.abs(nearest.y) > FLOAT32_LIMIT ||
		Math.abs(nearest.z) > FLOAT32_LIMIT) {
		return Result.err(OrientedBoundsError.OutOfRange);
	}
	return Result.ok(vec3(nearest.x as float32, nearest.y as float32, nearest.z as float32));
}

// True when the box and the sphere share a point other than a touching one, as for the axis-
// aligned box: the nearest point of the box lies strictly inside the sphere.
// PENDING3D: obb-in-sphere-overlap
export function inSphere(
	this b: OrientedBounds3D, sphere: Sphere3D,
): Result<boolean, OrientedBoundsError> {
	const _valid: int32 = try validateOrientedBounds(b);
	if (!finiteVec(sphere.center) || !Number.isFinite(sphere.radius)) {
		return Result.err(OrientedBoundsError.NonFinite);
	}
	const nearest: Local = closestWide(b, sphere.center);
	const dx: float64 = nearest.x - sphere.center.x;
	const dy: float64 = nearest.y - sphere.center.y;
	const dz: float64 = nearest.z - sphere.center.z;
	const r: float64 = sphere.radius as float64;
	return Result.ok(dx * dx + dy * dy + dz * dz < r * r);
}

// The eight corners: bit 0 of the index picks the +x side, bit 1 +y, bit 2 +z.
export function vertices(this b: OrientedBounds3D): Vec3[] {
	const out: Vec3[] = [];
	for (let i = 0; i < 8; i++) {
		const sx: float32 = (i & 1) == 0 ? -b.halfSize.x : b.halfSize.x;
		const sy: float32 = (i & 2) == 0 ? -b.halfSize.y : b.halfSize.y;
		const sz: float32 = (i & 4) == 0 ? -b.halfSize.z : b.halfSize.z;
		out.push(b.center + b.axisX.scaled(sx) + b.axisY.scaled(sy) + b.axisZ.scaled(sz));
	}
	return out;
}
