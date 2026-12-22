// Port of h3d.col.Bounds. Heaps' Bounds is a class that mutates in place; here it is a value
// struct of two Vec3, and the builders (addPoint, addPos, addBounds) take `ref`.

import { Vec3, Mat4, vec3 } from "../math/math3d";
import { Ray } from "./ray";
import { Sphere3D } from "./sphere";
import { FLOAT32_LIMIT, finiteVec } from "./colliderMath";

export struct Bounds3D {
	min: Vec3;
	max: Vec3;
}

export enum SphereBoundsError {
	NonFinite,
	OutOfRange,
}

// Heaps uses 1e20; float32 carries it exactly enough (max ~3.4e38) for the same role.
const EXTENT: float32 = 1e20;

export function empty(this typeof Bounds3D): Bounds3D {
	return { min: vec3(EXTENT, EXTENT, EXTENT), max: vec3(-EXTENT, -EXTENT, -EXTENT) };
}

export function all(this typeof Bounds3D): Bounds3D {
	return { min: vec3(-EXTENT, -EXTENT, -EXTENT), max: vec3(EXTENT, EXTENT, EXTENT) };
}

export function fromPoints(this typeof Bounds3D, min: Vec3, max: Vec3): Bounds3D {
	return { min: min, max: max };
}

// h3d.col.Bounds.fromValues(x, y, z, dx, dy, dz): a corner and a size.
export function fromValues(
	this typeof Bounds3D,
	x: float32,
	y: float32,
	z: float32,
	sizeX: float32,
	sizeY: float32,
	sizeZ: float32,
): Bounds3D {
	return { min: vec3(x, y, z), max: vec3(x + sizeX, y + sizeY, z + sizeZ) };
}

export function addPos(ref bounds: Bounds3D, x: float32, y: float32, z: float32): void {
	if (x < bounds.min.x) { bounds.min.x = x; }
	if (x > bounds.max.x) { bounds.max.x = x; }
	if (y < bounds.min.y) { bounds.min.y = y; }
	if (y > bounds.max.y) { bounds.max.y = y; }
	if (z < bounds.min.z) { bounds.min.z = z; }
	if (z > bounds.max.z) { bounds.max.z = z; }
}

// A NaN leaves the box as it was, so the caller answers for finite numbers; addSpherePos checks them.
export function growBySphere(
	ref bounds: Bounds3D, x: float32, y: float32, z: float32, radius: float32,
): void {
	const r: float64 = radius as float64;
	const minX: float64 = (x as float64) - r;
	const minY: float64 = (y as float64) - r;
	const minZ: float64 = (z as float64) - r;
	const maxX: float64 = (x as float64) + r;
	const maxY: float64 = (y as float64) + r;
	const maxZ: float64 = (z as float64) + r;
	if (minX < (bounds.min.x as float64)) { bounds.min.x = minX as float32; }
	if (minY < (bounds.min.y as float64)) { bounds.min.y = minY as float32; }
	if (minZ < (bounds.min.z as float64)) { bounds.min.z = minZ as float32; }
	if (maxX > (bounds.max.x as float64)) { bounds.max.x = maxX as float32; }
	if (maxY > (bounds.max.y as float64)) { bounds.max.y = maxY as float32; }
	if (maxZ > (bounds.max.z as float64)) { bounds.max.z = maxZ as float32; }
}

export function addSpherePos(
	ref bounds: Bounds3D,
	x: float32,
	y: float32,
	z: float32,
	radius: float32,
): Result<void, SphereBoundsError> {
	if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(z)
		|| !Number.isFinite(radius) || !finiteVec(bounds.min) || !finiteVec(bounds.max)) {
		return Result.err(SphereBoundsError.NonFinite);
	}
	const r: float64 = radius as float64;
	const minX: float64 = (x as float64) - r;
	const minY: float64 = (y as float64) - r;
	const minZ: float64 = (z as float64) - r;
	const maxX: float64 = (x as float64) + r;
	const maxY: float64 = (y as float64) + r;
	const maxZ: float64 = (z as float64) + r;
	if (minX < -FLOAT32_LIMIT || minY < -FLOAT32_LIMIT || minZ < -FLOAT32_LIMIT
		|| maxX > FLOAT32_LIMIT || maxY > FLOAT32_LIMIT || maxZ > FLOAT32_LIMIT) {
		return Result.err(SphereBoundsError.OutOfRange);
	}
	growBySphere(bounds, x, y, z, radius);
	return Result.ok(null);
}

export function addPoint(ref bounds: Bounds3D, point: Vec3): void {
	addPos(bounds, point.x, point.y, point.z);
}

// Heaps calls this `add`; that name is taken here by std's Set.add / HashSet.add, and a free
// function with a `ref` receiver takes part in that overload set (Compiler notes).
// Heaps' `add` merges with no emptiness test, so an empty box drags the result out to ±1e20;
// this returns early instead, so a mixed list gives the union of the non-empty boxes.
export function addBounds(ref bounds: Bounds3D, other: Bounds3D): void {
	if (other.isEmpty()) { return; }
	addPos(bounds, other.min.x, other.min.y, other.min.z);
	addPos(bounds, other.max.x, other.max.y, other.max.z);
}

export function isEmpty(this bounds: Bounds3D): boolean {
	return bounds.max.x < bounds.min.x ||
		bounds.max.y < bounds.min.y ||
		bounds.max.z < bounds.min.z;
}

// PENDING3D: bounds-empty-size-zero
export function size(this bounds: Bounds3D): Vec3 {
	if (bounds.isEmpty()) { return vec3(0.0, 0.0, 0.0); }
	return bounds.max - bounds.min;
}

export function center(this bounds: Bounds3D): Vec3 {
	if (bounds.isEmpty()) { return vec3(0.0, 0.0, 0.0); }
	return (bounds.min + bounds.max).scaled(0.5);
}

export function boundingRadius(this bounds: Bounds3D): float64 {
	if (bounds.isEmpty()) { return 0.0; }
	const x: float64 = (bounds.max.x as float64) - (bounds.min.x as float64);
	const y: float64 = (bounds.max.y as float64) - (bounds.min.y as float64);
	const z: float64 = (bounds.max.z as float64) - (bounds.min.z as float64);
	const cx: float64 = ((bounds.max.x as float64) + (bounds.min.x as float64)) * 0.5;
	const cy: float64 = ((bounds.max.y as float64) + (bounds.min.y as float64)) * 0.5;
	const cz: float64 = ((bounds.max.z as float64) + (bounds.min.z as float64)) * 0.5;
	return Math.sqrt(x * x + y * y + z * z) * 0.5 + Math.sqrt(cx * cx + cy * cy + cz * cz);
}

// Heaps' contains: min inclusive, max exclusive, so touching boxes do not both own a point.
export function contains(this bounds: Bounds3D, point: Vec3): boolean {
	return point.x >= bounds.min.x && point.x < bounds.max.x &&
		point.y >= bounds.min.y && point.y < bounds.max.y &&
		point.z >= bounds.min.z && point.z < bounds.max.z;
}

export function containsBounds(this bounds: Bounds3D, other: Bounds3D): boolean {
	return bounds.min.x <= other.min.x && bounds.min.y <= other.min.y &&
		bounds.min.z <= other.min.z && bounds.max.x >= other.max.x &&
		bounds.max.y >= other.max.y && bounds.max.z >= other.max.z;
}

export function containsSphere(this bounds: Bounds3D, center: Vec3, radius: float32): boolean {
	const x: float64 = center.x as float64;
	const y: float64 = center.y as float64;
	const z: float64 = center.z as float64;
	const r: float64 = radius as float64;
	return (bounds.min.x as float64) <= x - r && (bounds.max.x as float64) >= x + r &&
		(bounds.min.y as float64) <= y - r && (bounds.max.y as float64) >= y + r &&
		(bounds.min.z as float64) <= z - r && (bounds.max.z as float64) >= z + r;
}

// Heaps' collide: overlap on all three axes, touching counts.
export function collide(this bounds: Bounds3D, other: Bounds3D): boolean {
	return !(bounds.min.x > other.max.x || bounds.min.y > other.max.y ||
		bounds.min.z > other.max.z || bounds.max.x < other.min.x ||
		bounds.max.y < other.min.y || bounds.max.z < other.min.z);
}

export function intersection(this bounds: Bounds3D, other: Bounds3D): Bounds3D {
	return {
		min: vec3(
			Math.max(bounds.min.x, other.min.x),
			Math.max(bounds.min.y, other.min.y),
			Math.max(bounds.min.z, other.min.z),
		),
		max: vec3(
			Math.min(bounds.max.x, other.max.x),
			Math.min(bounds.max.y, other.max.y),
			Math.min(bounds.max.z, other.max.z),
		),
	};
}

export function offsetBy(this bounds: Bounds3D, delta: Vec3): Bounds3D {
	return { min: bounds.min + delta, max: bounds.max + delta };
}

// h3d.col.Bounds.transform(m): the eight corners through the matrix, re-bounded. An empty
// bounds stays empty, as in Heaps, rather than collapsing onto the matrix translation.
// PENDING3D: bounds-transformed-or
export function transformed(this bounds: Bounds3D, matrix: Mat4): Bounds3D {
	if (bounds.isEmpty()) { return bounds; }
	let out: Bounds3D = Bounds3D.empty();
	for (let corner = 0; corner < 8; corner++) {
		const point: Vec3 = vec3(
			(corner & 1) == 0 ? bounds.min.x : bounds.max.x,
			(corner & 2) == 0 ? bounds.min.y : bounds.max.y,
			(corner & 4) == 0 ? bounds.min.z : bounds.max.z,
		);
		addPoint(out, point * matrix);
	}
	return out;
}

// h3d.col.Bounds.rayIntersection: the distance at which the ray enters the box, or -1 when the
// slabs do not overlap. As in Heaps, a box around the origin or behind it answers a negative
// entry, so a caller that counts an origin inside as a hit also tests `contains`.
export function rayIntersection(this bounds: Bounds3D, ray: Ray): float32 {
	const x: Slab = slabOf(bounds.min.x, bounds.max.x, ray.origin.x, ray.direction.x);
	const y: Slab = slabOf(bounds.min.y, bounds.max.y, ray.origin.y, ray.direction.y);
	const z: Slab = slabOf(bounds.min.z, bounds.max.z, ray.origin.z, ray.direction.z);
	let exit: float32 = x.exit;
	if (y.exit < exit) { exit = y.exit; }
	if (z.exit < exit) { exit = z.exit; }
	let entry: float32 = x.entry;
	if (y.entry > entry) { entry = y.entry; }
	if (z.entry > entry) { entry = z.entry; }
	if (exit < entry) { return -1.0; }
	return entry;
}

struct Slab {
	entry: float32;
	exit: float32;
}

// Heaps divides by a zero direction component too. On a face plane that is 0/0, and through
// hxd.Math.min/max the max face then misses every ray and the min face hits every ray.
// PENDING3D: ray-bounds-parallel-on-face
function slabOf(low: float32, high: float32, origin: float32, direction: float32): Slab {
	if (direction == 0.0) {
		if (origin >= low && origin <= high) { return { entry: -UNBOUNDED, exit: UNBOUNDED }; }
		return { entry: UNBOUNDED, exit: -UNBOUNDED };
	}
	const toLow: float32 = (low - origin) / direction;
	const toHigh: float32 = (high - origin) / direction;
	if (toLow < toHigh) { return { entry: toLow, exit: toHigh }; }
	return { entry: toHigh, exit: toLow };
}

const UNBOUNDED: float32 = 3.0e38;

// The longest edge (Heaps' dimension), and the radius of the sphere around the box.
export function dimension(this bounds: Bounds3D): float32 {
	const extent: Vec3 = bounds.size();
	let longest: float32 = extent.x;
	if (extent.y > longest) { longest = extent.y; }
	if (extent.z > longest) { longest = extent.z; }
	return longest;
}

export function boundingSphereRadius(this bounds: Bounds3D): float32 {
	if (bounds.isEmpty()) { return 0.0; }
	const dx: float64 = (bounds.max.x as float64) - (bounds.min.x as float64);
	const dy: float64 = (bounds.max.y as float64) - (bounds.min.y as float64);
	const dz: float64 = (bounds.max.z as float64) - (bounds.min.z as float64);
	return (Math.sqrt(dx * dx + dy * dy + dz * dz) * 0.5) as float32;
}

// Zero for an empty box, as `size` and `center` answer, rather than clamping to the +1e20
// corner — the distance from that overflows float32 to infinity, and M10 would read it as a
// very far hit instead of no hit. A picker still has to test `isEmpty` itself.
export function closestPoint(this bounds: Bounds3D, point: Vec3): Vec3 {
	if (bounds.isEmpty()) { return vec3(0.0, 0.0, 0.0); }
	return vec3(
		clamp(point.x, bounds.min.x, bounds.max.x),
		clamp(point.y, bounds.min.y, bounds.max.y),
		clamp(point.z, bounds.min.z, bounds.max.z),
	);
}

function clamp(value: float32, low: float32, high: float32): float32 {
	if (value < low) { return low; }
	if (value > high) { return high; }
	return value;
}

// `Bounds{min=(0, 0, 0) size=(1, 2, 3)}`, Heaps' toString in the same shape. Allocates, so it
// stays out of the frame loop.
export function toString(this bounds: Bounds3D): string {
	if (bounds.isEmpty()) { return "Bounds{empty}"; }
	const extent: Vec3 = bounds.size();
	return `Bounds{min=(${bounds.min.x}, ${bounds.min.y}, ${bounds.min.z}) ` +
		`size=(${extent.x}, ${extent.y}, ${extent.z})}`;
}

// Overlap: the point of the box nearest the sphere's centre lies strictly inside the sphere.
export function inSphere(this bounds: Bounds3D, sphere: Sphere3D): boolean {
	if (bounds.isEmpty()) { return false; }
	const nearest: Vec3 = bounds.closestPoint(sphere.center);
	const dx: float64 = (nearest.x as float64) - (sphere.center.x as float64);
	const dy: float64 = (nearest.y as float64) - (sphere.center.y as float64);
	const dz: float64 = (nearest.z as float64) - (sphere.center.z as float64);
	const r: float64 = sphere.radius as float64;
	return dx * dx + dy * dy + dz * dz < r * r;
}

// The box grown or shrunk by `factor` about its centre; an empty box stays empty.
export function scaledAboutCenter(this bounds: Bounds3D, factor: float32): Bounds3D {
	if (bounds.isEmpty()) { return bounds; }
	const k: float64 = (factor as float64) * 0.5;
	const half: Vec3 = vec3(
		(((bounds.max.x as float64) - bounds.min.x) * k) as float32,
		(((bounds.max.y as float64) - bounds.min.y) * k) as float32,
		(((bounds.max.z as float64) - bounds.min.z) * k) as float32,
	);
	const middle: Vec3 = bounds.center();
	return { min: middle - half, max: middle + half };
}

export function volume(this bounds: Bounds3D): float64 {
	const extent: Vec3 = bounds.size();
	return (extent.x as float64) * (extent.y as float64) * (extent.z as float64);
}

export function toSphere(this bounds: Bounds3D): Sphere3D {
	return { center: bounds.center(), radius: bounds.boundingSphereRadius() };
}
