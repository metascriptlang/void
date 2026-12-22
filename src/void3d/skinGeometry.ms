import { vec3, Vec3, Mat4 } from "../math/math3d";
import {
	MeshData,
	MeshRayHit,
	stride,
	vertexCount,
	rayIntersection as intersectMesh,
	rayIntersectionElements as intersectElements,
} from "./meshData";
import { Ray } from "./ray";
import { Face } from "../gpu/state";
import { isLive } from "./scene";
import { SkinInfluences } from "./skinInfluences";
import { SkinPose, jointsLive, syncSkinPose } from "./skinPose";
import { Bounds3D, addPoint } from "./bounds";
import { finiteVec } from "./colliderMath";

const JOINT_BOX_FLOATS: int32 = 6;

export enum SkinGeometryError {
	Shape,
	Influence,
	Pose,
	NonFinite,
	Range,
}

export interface SkinGeometry {
	readonly pose: SkinPose;
	readonly source: MeshData;
	readonly influences: SkinInfluences;
	mesh: MeshData;
	pending: MeshData;
	ready: boolean;
	revision: uint64;
	// The box of the vertices each weighing joint moves, as its centre then half its size.
	jointBoxes: Vec<float32>;
	boxJoints: Vec<int32>;
	bounds: Bounds3D;
	boundsReady: boolean;
	boundsRevision: uint64;
}

function copied(source: Readonly<MeshData>): MeshData {
	let mesh = MeshData.empty();
	mesh.hasUvs = source.hasUvs;
	mesh.hasTangents = source.hasTangents;
	mesh.hasUvB = source.hasUvB;
	mesh.hasSkin = source.hasSkin;
	mesh.bounds = source.bounds;
	for (const value of source.vertices) { mesh.vertices.push(value); }
	for (const index of source.indices) { mesh.indices.push(index); }
	if (source.wideIndices !== null) {
		let wide: Vec<uint32> = [];
		for (const index of source.wideIndices) { wide.push(index); }
		mesh.wideIndices = move wide;
	}
	return move mesh;
}

export function bind(
	this typeof SkinGeometry,
	source: Readonly<MeshData>,
	influences: Readonly<SkinInfluences>,
	pose: SkinPose,
): Result<SkinGeometry, SkinGeometryError> {
	const count: int32 = source.vertexCount();
	if (count < 1 || !source.validIndices() ||
		source.vertices.length != count * source.stride() ||
		influences.joints.length != count * 4 || influences.weights.length != count * 4) {
		return Result.err(SkinGeometryError.Shape);
	}
	let canonical: SkinInfluences = { joints: [], weights: [] };
	for (let vertex = 0; vertex < count; vertex++) {
		let sum: float64 = 0.0;
		for (let slot = 0; slot < 4; slot++) {
			const at: int32 = vertex * 4 + slot;
			const joint: int32 = influences.joints[at];
			const weight: float32 = influences.weights[at];
			if (joint < 0 || joint >= pose.joints.length || !Number.isFinite(weight) ||
				weight < 0) {
				return Result.err(SkinGeometryError.Influence);
			}
			sum += weight as float64;
			canonical.joints.push(joint);
			canonical.weights.push(weight);
		}
		if (Math.abs(sum - 1.0) > 0.00001) { return Result.err(SkinGeometryError.Influence); }
	}
	const made: SkinGeometry = {
		pose: pose, source: copied(source), influences: move canonical,
		mesh: copied(source), pending: copied(source), ready: false, revision: 0,
		jointBoxes: [], boxJoints: [], bounds: Bounds3D.empty(),
		boundsReady: false, boundsRevision: 0,
	};
	made.fitJointBoxes();
	return Result.ok(made);
}

function fitJointBoxes(this geometry: SkinGeometry): void {
	const joints: int32 = geometry.pose.joints.length as int32;
	let low: Vec<float32> = [];
	let high: Vec<float32> = [];
	let used: Vec<boolean> = [];
	for (let joint = 0; joint < joints; joint++) {
		for (let axis = 0; axis < 3; axis++) { low.push(0.0); high.push(0.0); }
		used.push(false);
	}
	const count: int32 = geometry.source.vertexCount();
	const stride: int32 = geometry.source.stride();
	for (let vertex = 0; vertex < count; vertex++) {
		for (let slot = 0; slot < 4; slot++) {
			const influence: int32 = vertex * 4 + slot;
			if (geometry.influences.weights[influence] <= 0) { continue; }
			const joint: int32 = geometry.influences.joints[influence];
			for (let axis = 0; axis < 3; axis++) {
				const value: float32 = geometry.source.vertices[vertex * stride + axis];
				const at: int32 = joint * 3 + axis;
				if (!used[joint] || value < low[at]) { low[at] = value; }
				if (!used[joint] || value > high[at]) { high[at] = value; }
			}
			used[joint] = true;
		}
	}
	geometry.jointBoxes = [];
	geometry.boxJoints = [];
	for (let joint = 0; joint < joints; joint++) {
		if (!used[joint]) { continue; }
		geometry.boxJoints.push(joint);
		for (let axis = 0; axis < 3; axis++) {
			geometry.jointBoxes.push((low[joint * 3 + axis] + high[joint * 3 + axis]) * 0.5);
		}
		for (let axis = 0; axis < 3; axis++) {
			geometry.jointBoxes.push((high[joint * 3 + axis] - low[joint * 3 + axis]) * 0.5);
		}
	}
	geometry.boundsReady = false;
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

export function syncBounds(this geometry: SkinGeometry): Result<int32, SkinGeometryError> {
	geometry.boundsReady = false;
	const joints: int32 = geometry.pose.joints.length as int32;
	if (!geometry.pose.ready || geometry.pose.jointMatrices.length != joints) {
		return Result.err(SkinGeometryError.Pose);
	}
	if (geometry.jointBoxes.length != geometry.boxJoints.length * JOINT_BOX_FLOATS) {
		return Result.err(SkinGeometryError.Shape);
	}
	if (!geometry.pose.jointsLive()) { return Result.err(SkinGeometryError.Pose); }
	let bounds = Bounds3D.empty();
	let spread: float64 = 0.0;
	for (let box = 0; box < geometry.boxJoints.length; box++) {
		const at: int32 = box * JOINT_BOX_FLOATS;
		spread += growByJointBox(bounds, geometry.pose.jointMatrices[geometry.boxJoints[box]],
			vec3(geometry.jointBoxes[at], geometry.jointBoxes[at + 1], geometry.jointBoxes[at + 2]),
			vec3(geometry.jointBoxes[at + 3], geometry.jointBoxes[at + 4],
				geometry.jointBoxes[at + 5]));
	}
	if (!Number.isFinite(spread)) { return Result.err(SkinGeometryError.NonFinite); }
	geometry.bounds = bounds;
	geometry.boundsRevision = geometry.pose.revision;
	geometry.boundsReady = true;
	return Result.ok(joints);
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
	if (vertices.length != geometry.source.vertices.length) {
		return Result.err(SkinGeometryError.Shape);
	}
	for (let i = 0; i < vertices.length; i++) { geometry.source.vertices[i] = vertices[i]; }
	geometry.ready = false;
	geometry.fitJointBoxes();
	return Result.ok(geometry.source.vertexCount());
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
	if (!geometry.pose.ready || geometry.pose.jointMatrices.length != geometry.pose.joints.length) {
		return Result.err(SkinGeometryError.Pose);
	}
	for (const joint of geometry.pose.joints) {
		if (!isLive(geometry.pose.scene, joint)) { return Result.err(SkinGeometryError.Pose); }
	}
	const count: int32 = geometry.source.vertexCount();
	const stride: int32 = geometry.source.stride();
	if (geometry.pending.vertices.length != geometry.source.vertices.length ||
		geometry.influences.joints.length != count * 4 ||
		geometry.influences.weights.length != count * 4) {
		return Result.err(SkinGeometryError.Shape);
	}
	let bounds = Bounds3D.empty();
	for (let vertex = 0; vertex < count; vertex++) {
		const at: int32 = vertex * stride;
		const point: Vec3 = vec3(
			geometry.source.vertices[at],
			geometry.source.vertices[at + 1],
			geometry.source.vertices[at + 2],
		);
		let result: Vec3 = vec3(0, 0, 0);
		for (let slot = 0; slot < 4; slot++) {
			const influence: int32 = vertex * 4 + slot;
			const weight: float32 = geometry.influences.weights[influence];
			if (weight == 0) { continue; }
			const joint: int32 = geometry.influences.joints[influence];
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
	if (!geometry.ready || !geometry.pose.ready || geometry.revision != geometry.pose.revision) {
		return false;
	}
	for (const joint of geometry.pose.joints) {
		if (!isLive(geometry.pose.scene, joint)) { return false; }
	}
	return true;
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
