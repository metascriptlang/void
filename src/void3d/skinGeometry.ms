import { vec3, Vec3, Mat4 } from "../math/math3d";
import {
	MeshData,
	MeshRayHit,
	copy,
	stride,
	vertexCount,
	rayIntersection as intersectMesh,
	rayIntersectionElements as intersectElements,
} from "./meshData";
import { Ray } from "./ray";
import { Face } from "../gpu/state";
import { SkinInfluences } from "./skinInfluences";
import { SkinPose, jointsLive, syncSkinPose } from "./skinPose";
import { Bounds3D, addPoint } from "./bounds";
import { finiteVec } from "./colliderMath";

export enum SkinGeometryError {
	Shape,
	Influence,
	Pose,
	NonFinite,
	Range,
}

// The box of the vertices one joint weighs on.
export struct JointBox {
	joint: int32;
	centre: Vec3;
	half: Vec3;
}

// A mesh in its bind pose and the joints that weigh on it, held once for every geometry bound to
// it.
export interface SkinShape {
	readonly source: MeshData;
	readonly influences: SkinInfluences;
	// One more than the highest joint an influence names.
	joints: int32;
	jointBoxes: Vec<JointBox>;
}

export interface SkinGeometry {
	readonly pose: SkinPose;
	shape: Readonly<SkinShape>;
	// The bind pose's shape, whatever a morph made of `shape`.
	readonly resting: Readonly<SkinShape>;
	// How far a morph the GPU adds may move any vertex of `shape`, by axis.
	reach: Bounds3D;
	// The shape of a morphed geometry, its own because the morph writes the vertices.
	morphed: SkinShape | null;
	// The posed vertices, empty until the first deform.
	mesh: MeshData;
	pending: MeshData;
	ready: boolean;
	revision: uint64;
	bounds: Bounds3D;
	boundsReady: boolean;
	boundsRevision: uint64;
}

const STILL: Bounds3D = { min: { x: 0.0, y: 0.0, z: 0.0 }, max: { x: 0.0, y: 0.0, z: 0.0 } };

export function of(
	this typeof SkinShape,
	source: Readonly<MeshData>,
	influences: Readonly<SkinInfluences>,
): Result<SkinShape, SkinGeometryError> {
	const count: int32 = source.vertexCount();
	if (count < 1 || !source.validIndices() ||
		source.vertices.length != count * source.stride() ||
		influences.joints.length != count * 4 || influences.weights.length != count * 4) {
		return Result.err(SkinGeometryError.Shape);
	}
	let canonical: SkinInfluences = { joints: [], weights: [] };
	let joints: int32 = 0;
	for (let vertex = 0; vertex < count; vertex++) {
		let sum: float64 = 0.0;
		for (let slot = 0; slot < 4; slot++) {
			const at: int32 = vertex * 4 + slot;
			const joint: int32 = influences.joints[at];
			const weight: float32 = influences.weights[at];
			if (joint < 0 || !Number.isFinite(weight) || weight < 0) {
				return Result.err(SkinGeometryError.Influence);
			}
			joints = Math.max(joints, joint + 1);
			sum += weight as float64;
			canonical.joints.push(joint);
			canonical.weights.push(weight);
		}
		if (Math.abs(sum - 1.0) > 0.00001) { return Result.err(SkinGeometryError.Influence); }
	}
	const made: SkinShape = {
		source: source.copy(), influences: move canonical, joints: joints, jointBoxes: [],
	};
	made.fitJointBoxes();
	return Result.ok(made);
}

export function bindShape(
	this typeof SkinGeometry, shape: Readonly<SkinShape>, pose: SkinPose,
): Result<SkinGeometry, SkinGeometryError> {
	if (shape.joints > pose.joints.length) { return Result.err(SkinGeometryError.Influence); }
	return Result.ok({
		pose: pose, shape: shape, resting: shape, reach: STILL, morphed: null, mesh: MeshData.empty(), pending: MeshData.empty(),
		ready: false, revision: 0, bounds: Bounds3D.empty(), boundsReady: false, boundsRevision: 0,
	});
}

export function bind(
	this typeof SkinGeometry,
	source: Readonly<MeshData>,
	influences: Readonly<SkinInfluences>,
	pose: SkinPose,
): Result<SkinGeometry, SkinGeometryError> {
	return SkinGeometry.bindShape(try SkinShape.of(source, influences), pose);
}

function fitJointBoxes(this shape: SkinShape): void {
	const joints: int32 = shape.joints;
	let low: Vec<float32> = [];
	let high: Vec<float32> = [];
	let used: Vec<boolean> = [];
	for (let joint = 0; joint < joints; joint++) {
		for (let axis = 0; axis < 3; axis++) { low.push(0.0); high.push(0.0); }
		used.push(false);
	}
	const count: int32 = shape.source.vertexCount();
	const stride: int32 = shape.source.stride();
	for (let vertex = 0; vertex < count; vertex++) {
		for (let slot = 0; slot < 4; slot++) {
			const influence: int32 = vertex * 4 + slot;
			if (shape.influences.weights[influence] <= 0) { continue; }
			const joint: int32 = shape.influences.joints[influence];
			for (let axis = 0; axis < 3; axis++) {
				const value: float32 = shape.source.vertices[vertex * stride + axis];
				const at: int32 = joint * 3 + axis;
				if (!used[joint] || value < low[at]) { low[at] = value; }
				if (!used[joint] || value > high[at]) { high[at] = value; }
			}
			used[joint] = true;
		}
	}
	shape.jointBoxes = [];
	for (let joint = 0; joint < joints; joint++) {
		if (!used[joint]) { continue; }
		const at: int32 = joint * 3;
		shape.jointBoxes.push({
			joint: joint,
			centre: vec3(
				(low[at] + high[at]) * 0.5, (low[at + 1] + high[at + 1]) * 0.5,
				(low[at + 2] + high[at + 2]) * 0.5,
			),
			half: vec3(
				(high[at] - low[at]) * 0.5, (high[at + 1] - low[at + 1]) * 0.5,
				(high[at + 2] - low[at + 2]) * 0.5,
			),
		});
	}
}

@inline function magnitude(a: float32): float32 { return a < 0.0 ? -a : a; }

// Grows `bounds` by the box that holds the moved joint box (Arvo, Graphics Gems 1990). The answer
// is finite only when every bound it wrote is: a comparison with NaN is false and would hide one.
@inline function growByJointBox(
	ref bounds: Bounds3D, m: Readonly<Mat4>, centre: Vec3, half: Vec3,
): float64 {
	const x: float32 = centre.x * m.m11 + centre.y * m.m21 + centre.z * m.m31 + m.m41;
	const y: float32 = centre.x * m.m12 + centre.y * m.m22 + centre.z * m.m32 + m.m42;
	const z: float32 = centre.x * m.m13 + centre.y * m.m23 + centre.z * m.m33 + m.m43;
	const alongX: float32 =
		half.x * magnitude(m.m11) + half.y * magnitude(m.m21) + half.z * magnitude(m.m31);
	const alongY: float32 =
		half.x * magnitude(m.m12) + half.y * magnitude(m.m22) + half.z * magnitude(m.m32);
	const alongZ: float32 =
		half.x * magnitude(m.m13) + half.y * magnitude(m.m23) + half.z * magnitude(m.m33);
	const minX: float32 = x - alongX; const maxX: float32 = x + alongX;
	const minY: float32 = y - alongY; const maxY: float32 = y + alongY;
	const minZ: float32 = z - alongZ; const maxZ: float32 = z + alongZ;
	if (minX < bounds.min.x) { bounds.min.x = minX; }
	if (minY < bounds.min.y) { bounds.min.y = minY; }
	if (minZ < bounds.min.z) { bounds.min.z = minZ; }
	if (maxX > bounds.max.x) { bounds.max.x = maxX; }
	if (maxY > bounds.max.y) { bounds.max.y = maxY; }
	if (maxZ > bounds.max.z) { bounds.max.z = maxZ; }
	return ((minX as float64) + maxX) + ((minY as float64) + maxY) + ((minZ as float64) + maxZ);
}

// Whether the pose holds a matrix for each of its joints, all of them still in the scene.
function posed(this pose: Readonly<SkinPose>): boolean {
	return pose.ready && pose.jointMatrices.length == pose.joints.length && pose.jointsLive();
}

export function syncBounds(this geometry: SkinGeometry): Result<int32, SkinGeometryError> {
	geometry.boundsReady = false;
	if (!geometry.pose.posed()) { return Result.err(SkinGeometryError.Pose); }
	let bounds = Bounds3D.empty();
	let spread: float64 = 0.0;
	const middle: Vec3 = (geometry.reach.max + geometry.reach.min).scaled(0.5);
	const around: Vec3 = (geometry.reach.max - geometry.reach.min).scaled(0.5);
	for (const box of geometry.shape.jointBoxes) {
		const matrix = geometry.pose.jointMatrices[box.joint];
		spread += growByJointBox(bounds, matrix, box.centre + middle, box.half + around);
	}
	if (!Number.isFinite(spread)) { return Result.err(SkinGeometryError.NonFinite); }
	geometry.bounds = bounds;
	geometry.boundsRevision = geometry.pose.revision;
	geometry.boundsReady = true;
	return Result.ok(geometry.pose.joints.length as int32);
}

export function boundsCurrent(this geometry: Readonly<SkinGeometry>): boolean {
	return geometry.boundsReady && geometry.pose.ready &&
		geometry.boundsRevision == geometry.pose.revision;
}

export function deformIfStale(this geometry: SkinGeometry): Result<int32, SkinGeometryError> {
	if (geometry.spatialReady()) { return Result.ok(0); }
	return geometry.deformPublished();
}

// A morphed pose of the bind mesh: the next deform skins these vertices instead of the bind ones.
export function setSourceVertices(
	this geometry: SkinGeometry,
	vertices: Readonly<Span<float32>>,
): Result<int32, SkinGeometryError> {
	if (vertices.length != geometry.shape.source.vertices.length) {
		return Result.err(SkinGeometryError.Shape);
	}
	const own: SkinShape = geometry.morphed ??
		try SkinShape.of(geometry.shape.source, geometry.shape.influences);
	geometry.morphed = own;
	geometry.shape = own;
	geometry.reach = STILL;
	for (let i = 0; i < vertices.length; i++) { own.source.vertices[i] = vertices[i]; }
	geometry.ready = false;
	geometry.boundsReady = false;
	own.fitJointBoxes();
	return Result.ok(geometry.shape.source.vertexCount());
}

// The bind pose again, for a mesh the GPU morphs by at most `reach` before it is skinned: weights
// are at least 0 and sum to 1, so a joint's box grown by it holds the vertices the joint moves.
export function coverMorph(this geometry: SkinGeometry, reach: Bounds3D): void {
	geometry.shape = geometry.resting;
	geometry.reach = reach;
	geometry.ready = false;
	geometry.boundsReady = false;
}

export function syncGeometry(this geometry: SkinGeometry): Result<int32, SkinGeometryError> {
	geometry.ready = false;
	geometry.boundsReady = false;
	const synced = geometry.pose.syncSkinPose();
	if (!synced.ok) { return Result.err(SkinGeometryError.Pose); }
	const _bounds: int32 = try geometry.syncBounds();
	return geometry.deformPublished();
}

export function deformPublished(this geometry: SkinGeometry): Result<int32, SkinGeometryError> {
	geometry.ready = false;
	if (!geometry.pose.posed()) { return Result.err(SkinGeometryError.Pose); }
	const count: int32 = geometry.shape.source.vertexCount();
	const stride: int32 = geometry.shape.source.stride();
	if (geometry.pending.vertices.length == 0) { geometry.pending = geometry.shape.source.copy(); }
	if (geometry.pending.vertices.length != geometry.shape.source.vertices.length ||
		geometry.shape.influences.joints.length != count * 4 ||
		geometry.shape.influences.weights.length != count * 4) {
		return Result.err(SkinGeometryError.Shape);
	}
	let bounds = Bounds3D.empty();
	for (let vertex = 0; vertex < count; vertex++) {
		const at: int32 = vertex * stride;
		const point: Vec3 = vec3(
			geometry.shape.source.vertices[at],
			geometry.shape.source.vertices[at + 1],
			geometry.shape.source.vertices[at + 2],
		);
		let result: Vec3 = vec3(0, 0, 0);
		for (let slot = 0; slot < 4; slot++) {
			const influence: int32 = vertex * 4 + slot;
			const weight: float32 = geometry.shape.influences.weights[influence];
			if (weight == 0) { continue; }
			const joint: int32 = geometry.shape.influences.joints[influence];
			const matrix = geometry.pose.jointMatrices[joint];
			const transformed: Vec3 = point * matrix;
			result.x += transformed.x * weight;
			result.y += transformed.y * weight;
			result.z += transformed.z * weight;
		}
		if (!finiteVec(result)) {
			return Result.err(SkinGeometryError.NonFinite);
		}
		geometry.pending.vertices[at] = result.x;
		geometry.pending.vertices[at + 1] = result.y;
		geometry.pending.vertices[at + 2] = result.z;
		addPoint(bounds, result);
	}
	geometry.pending.bounds = bounds;
	const previous = move geometry.mesh;
	geometry.mesh = move geometry.pending;
	geometry.pending = move previous;
	geometry.revision = geometry.pose.revision;
	geometry.ready = true;
	return Result.ok(count);
}

export function spatialReady(this geometry: Readonly<SkinGeometry>): boolean {
	return geometry.ready && geometry.pose.ready &&
		geometry.revision == geometry.pose.revision && geometry.pose.jointsLive();
}

export function rayIntersectionElements(
	this geometry: Readonly<SkinGeometry>,
	ray: Ray,
	face: Face,
	base: int32,
	count: int32,
): Result<MeshRayHit, SkinGeometryError> {
	if (!geometry.spatialReady()) { return Result.err(SkinGeometryError.Pose); }
	const hit = intersectElements(geometry.mesh, ray, face, base, count);
	if (!hit.ok) { return Result.err(SkinGeometryError.Range); }
	return Result.ok(hit.value);
}

export function rayIntersection(
	this geometry: Readonly<SkinGeometry>,
	ray: Ray,
	face: Face,
): Result<MeshRayHit, SkinGeometryError> {
	if (!geometry.spatialReady()) { return Result.err(SkinGeometryError.Pose); }
	return Result.ok(intersectMesh(geometry.mesh, ray, face));
}
