import { Mat4, Vec3, vec3, scaling, rotationY, translation } from "../math/math3d";
import {
	MeshData,
	MeshError,
	Rgba,
	LIT_TEXTURED_TANGENT_VERTEX_STRIDE,
	addVertex,
	addSphere,
	addDisc,
	addCapsuleX,
	addCapsuleY,
	addCapsuleZ,
	addTexturedCube,
	addUniformTexturedCube,
	addTangents,
	transform,
} from "../void3d/meshData";
import { Bounds3D } from "../void3d/bounds";
import { approx, sameLanes } from "./helpers";

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const PI: float32 = 3.141592653589793;

const HALF_SPHERE_POSITIONS: Vec<float32> = [
	0.0, 2.0, 0.0, 0.0, 2.0, 0.0, 0.0, 2.0, 0.0, 0.0, 2.0, 0.0, 0.0, 2.0, 0.0,
	1.414214, 1.414214, 0.0, 0.0, 1.414214, 1.414214, -1.414214, 1.414214, 0.0,
	0.0, 1.414214, -1.414214, 1.414214, 1.414214, 0.0, 2.0, 0.0, 0.0, 0.0, 0.0,
	2.0, -2.0, 0.0, 0.0, 0.0, 0.0, -2.0, 2.0, 0.0, 0.0,
];

const HALF_SPHERE_INDICES: Vec<uint32> = [
	0, 6, 5, 1, 7, 6, 2, 8, 7, 3, 9, 8, 6, 11, 5, 5, 11, 10, 7, 12, 6, 6, 12, 11,
	8, 13, 7, 7, 13, 12, 9, 14, 8, 8, 14, 13,
];

const CAPSULE_X_POSITIONS: Vec<float32> = [
	-1.0, 1.0, 0.0, -1.0, 1.0, 0.0, -1.0, 1.0, 0.0, -1.0, 1.0, 0.0, -1.0, 0.5,
	0.866025, -1.75, 0.5, 0.433013, -1.75, 0.5, -0.433013, -1.0, 0.5, -0.866025,
	-1.0, -0.5, 0.866025, -1.75, -0.5, 0.433013, -1.75, -0.5, -0.433013, -1.0,
	-0.5, -0.866025, -1.0, -1.0, 0.0, -1.0, -1.0, 0.0, -1.0, -1.0, 0.0, -1.0,
	-1.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0,
	0.5, -0.866025, 1.75, 0.5, -0.433013, 1.75, 0.5, 0.433013, 1.0, 0.5,
	0.866025, 1.0, -0.5, -0.866025, 1.75, -0.5, -0.433013, 1.75, -0.5, 0.433013,
	1.0, -0.5, 0.866025, 1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0,
	-1.0, 0.0, -1.0, 1.0, 0.0, 1.0, 1.0, 0.0, -1.0, 0.5, 0.866025, 1.0, 0.5,
	0.866025, -1.0, -0.5, 0.866025, 1.0, -0.5, 0.866025, -1.0, -1.0, 0.0, 1.0,
	-1.0, 0.0, -1.0, -0.5, -0.866025, 1.0, -0.5, -0.866025, -1.0, 0.5, -0.866025,
	1.0, 0.5, -0.866025, -1.0, 1.0, 0.0, 1.0, 1.0, 0.0,
];

const CAPSULE_X_NORMALS: Vec<float32> = [
	0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5,
	0.866025, -0.75, 0.5, 0.433013, -0.75, 0.5, -0.433013, 0.0, 0.5, -0.866025,
	0.0, -0.5, 0.866025, -0.75, -0.5, 0.433013, -0.75, -0.5, -0.433013, 0.0,
	-0.5, -0.866025, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0,
	0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5,
	-0.866025, 0.75, 0.5, -0.433013, 0.75, 0.5, 0.433013, 0.0, 0.5, 0.866025,
	0.0, -0.5, -0.866025, 0.75, -0.5, -0.433013, 0.75, -0.5, 0.433013, 0.0, -0.5,
	0.866025, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0,
	0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5, 0.866025, 0.0, 0.5, 0.866025, 0.0,
	-0.5, 0.866025, 0.0, -0.5, 0.866025, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0,
	-0.5, -0.866025, 0.0, -0.5, -0.866025, 0.0, 0.5, -0.866025, 0.0, 0.5,
	-0.866025, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0,
];

const CAPSULE_Z_POSITIONS: Vec<float32> = [
	0.0, 1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0, -1.0, -0.866025,
	0.5, -1.0, -0.433013, 0.5, -1.75, 0.433013, 0.5, -1.75, 0.866025, 0.5, -1.0,
	-0.866025, -0.5, -1.0, -0.433013, -0.5, -1.75, 0.433013, -0.5, -1.75,
	0.866025, -0.5, -1.0, 0.0, -1.0, -1.0, 0.0, -1.0, -1.0, 0.0, -1.0, -1.0, 0.0,
	-1.0, -1.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0,
	0.866025, 0.5, 1.0, 0.433013, 0.5, 1.75, -0.433013, 0.5, 1.75, -0.866025,
	0.5, 1.0, 0.866025, -0.5, 1.0, 0.433013, -0.5, 1.75, -0.433013, -0.5, 1.75,
	-0.866025, -0.5, 1.0, 0.0, -1.0, 1.0, 0.0, -1.0, 1.0, 0.0, -1.0, 1.0, 0.0,
	-1.0, 1.0, 0.0, 1.0, -1.0, 0.0, 1.0, 1.0, -0.866025, 0.5, -1.0, -0.866025,
	0.5, 1.0, -0.866025, -0.5, -1.0, -0.866025, -0.5, 1.0, 0.0, -1.0, -1.0, 0.0,
	-1.0, 1.0, 0.866025, -0.5, -1.0, 0.866025, -0.5, 1.0, 0.866025, 0.5, -1.0,
	0.866025, 0.5, 1.0, 0.0, 1.0, -1.0, 0.0, 1.0, 1.0,
];

const CAPSULE_Z_NORMALS: Vec<float32> = [
	0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, -0.866025, 0.5,
	0.0, -0.433013, 0.5, -0.75, 0.433013, 0.5, -0.75, 0.866025, 0.5, 0.0,
	-0.866025, -0.5, 0.0, -0.433013, -0.5, -0.75, 0.433013, -0.5, -0.75,
	0.866025, -0.5, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0,
	-1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0,
	0.866025, 0.5, 0.0, 0.433013, 0.5, 0.75, -0.433013, 0.5, 0.75, -0.866025,
	0.5, 0.0, 0.866025, -0.5, 0.0, 0.433013, -0.5, 0.75, -0.433013, -0.5, 0.75,
	-0.866025, -0.5, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0,
	-1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, -0.866025, 0.5, 0.0, -0.866025, 0.5,
	0.0, -0.866025, -0.5, 0.0, -0.866025, -0.5, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0,
	0.0, 0.866025, -0.5, 0.0, 0.866025, -0.5, 0.0, 0.866025, 0.5, 0.0, 0.866025,
	0.5, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0,
];

const CAPSULE_Y_POSITIONS: Vec<float32> = [
	1.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0, 0.0, 0.5, 1.0,
	0.866025, 0.5, 1.75, 0.433013, 0.5, 1.75, -0.433013, 0.5, 1.0, -0.866025,
	-0.5, 1.0, 0.866025, -0.5, 1.75, 0.433013, -0.5, 1.75, -0.433013, -0.5, 1.0,
	-0.866025, -1.0, 1.0, 0.0, -1.0, 1.0, 0.0, -1.0, 1.0, 0.0, -1.0, 1.0, 0.0,
	1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 0.5, -1.0,
	-0.866025, 0.5, -1.75, -0.433013, 0.5, -1.75, 0.433013, 0.5, -1.0, 0.866025,
	-0.5, -1.0, -0.866025, -0.5, -1.75, -0.433013, -0.5, -1.75, 0.433013, -0.5,
	-1.0, 0.866025, -1.0, -1.0, 0.0, -1.0, -1.0, 0.0, -1.0, -1.0, 0.0, -1.0,
	-1.0, 0.0, 1.0, 1.0, 0.0, 1.0, -1.0, 0.0, 0.5, 1.0, 0.866025, 0.5, -1.0,
	0.866025, -0.5, 1.0, 0.866025, -0.5, -1.0, 0.866025, -1.0, 1.0, 0.0, -1.0,
	-1.0, 0.0, -0.5, 1.0, -0.866025, -0.5, -1.0, -0.866025, 0.5, 1.0, -0.866025,
	0.5, -1.0, -0.866025, 1.0, 1.0, 0.0, 1.0, -1.0, 0.0,
];

const CAPSULE_Y_NORMALS: Vec<float32> = [
	1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5, 0.0,
	0.866025, 0.5, 0.75, 0.433013, 0.5, 0.75, -0.433013, 0.5, 0.0, -0.866025,
	-0.5, 0.0, 0.866025, -0.5, 0.75, 0.433013, -0.5, 0.75, -0.433013, -0.5, 0.0,
	-0.866025, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0,
	1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5, 0.0,
	-0.866025, 0.5, -0.75, -0.433013, 0.5, -0.75, 0.433013, 0.5, 0.0, 0.866025,
	-0.5, 0.0, -0.866025, -0.5, -0.75, -0.433013, -0.5, -0.75, 0.433013, -0.5,
	0.0, 0.866025, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0, -1.0, 0.0,
	0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5, 0.0, 0.866025, 0.5, 0.0, 0.866025,
	-0.5, 0.0, 0.866025, -0.5, 0.0, 0.866025, -1.0, 0.0, 0.0, -1.0, 0.0, 0.0,
	-0.5, 0.0, -0.866025, -0.5, 0.0, -0.866025, 0.5, 0.0, -0.866025, 0.5, 0.0,
	-0.866025, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0,
];

const CAPSULE_INDICES: Vec<uint32> = [
	0, 5, 4, 1, 6, 5, 2, 7, 6, 5, 9, 4, 4, 9, 8, 6, 10, 5, 5, 10, 9, 7, 11, 6, 6,
	11, 10, 9, 13, 8, 10, 14, 9, 11, 15, 10, 16, 21, 20, 17, 22, 21, 18, 23, 22,
	21, 25, 20, 20, 25, 24, 22, 26, 21, 21, 26, 25, 23, 27, 22, 22, 27, 26, 25,
	29, 24, 26, 30, 25, 27, 31, 26, 32, 34, 33, 33, 34, 35, 34, 36, 35, 35, 36,
	37, 36, 38, 37, 37, 38, 39, 38, 40, 39, 39, 40, 41, 40, 42, 41, 41, 42, 43,
	42, 44, 43, 43, 44, 45,
];

const SECTOR_POSITIONS: Vec<float32> = [
	0.0, 0.0, 2.0, -0.765367, 0.0, 1.847759, -1.414214, 0.0, 1.414214, -1.847759,
	0.0, 0.765367, -2.0, 0.0, 0.0, 0.0, 0.0, 0.0,
];

const SECTOR_INDICES: Vec<uint32> = [
	0, 5, 1, 1, 5, 2, 2, 5, 3, 3, 5, 4,
];

function positionAt(data: MeshData, index: int32): Vec3 {
	const at: int32 = index * data.stride();
	return vec3(data.vertices[at], data.vertices[at + 1], data.vertices[at + 2]);
}

function normalAt(data: MeshData, index: int32): Vec3 {
	const at: int32 = index * data.stride();
	return vec3(data.vertices[at + 3], data.vertices[at + 4], data.vertices[at + 5]);
}

function matchesAt(
	data: MeshData,
	expected: Readonly<Span<float32>>,
	offset: int32,
): boolean {
	if (data.vertexCount() * 3 != (expected.length as int32)) { return false; }
	const width: int32 = data.stride();
	for (let i = 0; i < data.vertexCount(); i++) {
		for (let k = 0; k < 3; k++) {
			const made: float32 = data.vertices[i * width + offset + k];
			if (!approx(made, expected[i * 3 + k])) { return false; }
		}
	}
	return true;
}

function indicesMatch(data: MeshData, expected: Readonly<Span<uint32>>): boolean {
	if (data.indexCount() != (expected.length as int32)) { return false; }
	for (let i = 0; i < data.indexCount(); i++) {
		if (data.indexAt(i) != expected[i]) { return false; }
	}
	return true;
}

function sameIndices(a: MeshData, b: MeshData): boolean {
	if (a.indexCount() != b.indexCount()) { return false; }
	for (let i = 0; i < a.indexCount(); i++) {
		if (a.indexAt(i) != b.indexAt(i)) { return false; }
	}
	return true;
}

function cornerOf(data: MeshData, corner: int32): int32 {
	return data.isIndexed() ? data.indexAt(corner) as int32 : corner;
}

// Every non-degenerate triangle turns counter-clockwise towards its vertex normals.
function frontFacing(data: MeshData): boolean {
	for (let t = 0; t < data.triangleCount(); t++) {
		const a: int32 = cornerOf(data, t * 3);
		const b: int32 = cornerOf(data, t * 3 + 1);
		const c: int32 = cornerOf(data, t * 3 + 2);
		const p = positionAt(data, a);
		const face = (positionAt(data, b) - p).cross(positionAt(data, c) - p);
		if (face.lengthSquared() < 1e-8) { continue; }
		const normals = normalAt(data, a) + normalAt(data, b) + normalAt(data, c);
		if (face.dot(normals) <= 0.0) { return false; }
	}
	return true;
}

function untouched(data: MeshData): boolean {
	return data.vertexCount() == 0 && data.indexCount() == 0 && data.bounds.isEmpty();
}

test "a half sphere keeps the source rings and closes its open rim row" {
	let data = MeshData.empty();
	const made = addSphere(data, 2.0, WHITE, 4, 2, 0.5);
	assert made.ok;
	assert matchesAt(data, HALF_SPHERE_POSITIONS, 0);
	assert indicesMatch(data, HALF_SPHERE_INDICES);
	assert data.triangleCount() == 4 * (2 * 2 - 1) && data.validIndices();
	assert frontFacing(data);
	for (let i = 0; i < data.vertexCount(); i++) {
		assert approx(normalAt(data, i).dot(positionAt(data, i)), 2.0);
	}
	let quarter = MeshData.withUvs();
	assert addSphere(quarter, 1.0, WHITE, 8, 3, 0.25).ok;
	const rim: float32 = Math.cos(PI * 0.25) as float32;
	for (let i = 27; i < 36; i++) { assert approx(positionAt(quarter, i).y, rim); }
	assert approx(quarter.bounds.min.y, rim) && frontFacing(quarter);
	assert approx(quarter.vertices[35 * quarter.stride() + 7], 1.0);
}

test "a whole sphere is the same with the portion omitted or one" {
	let omitted = MeshData.withUvs();
	let whole = MeshData.withUvs();
	assert addSphere(omitted, 2.0, WHITE, 8, 6).ok;
	assert addSphere(whole, 2.0, WHITE, 8, 6, 1.0).ok;
	assert sameLanes(omitted.vertices, whole.vertices) && sameIndices(omitted, whole);
	assert omitted.triangleCount() == 8 * 10;
}

test "a sphere portion outside zero to one refuses before writing" {
	for (const portion of [0.0, -0.5, 1.5, NaN as float32, Infinity as float32]) {
		let data = MeshData.empty();
		const refused = addSphere(data, 1.0, WHITE, 8, 6, portion as float32);
		assert !refused.ok;
		if (!refused.ok) { assert refused.error == MeshError.SphereParameters; }
		assert untouched(data);
	}
}

test "a disc sector runs from its start through its length with the center last" {
	let data = MeshData.withUvs();
	assert addDisc(data, 2.0, WHITE, 4, PI * 0.5, PI * 0.5).ok;
	assert matchesAt(data, SECTOR_POSITIONS, 0);
	assert indicesMatch(data, SECTOR_INDICES);
	assert data.validIndices() && frontFacing(data);
	const width: int32 = data.stride();
	for (let i = 0; i < data.vertexCount(); i++) {
		const point = positionAt(data, i);
		assert approx(data.vertices[i * width + 6], (point.x / 2.0 + 1.0) * 0.5);
		assert approx(data.vertices[i * width + 7], (point.z / 2.0 + 1.0) * 0.5);
	}
}

test "a full turn from another start stays a closed fan" {
	let turned = MeshData.empty();
	assert addDisc(turned, 1.0, WHITE, 8, PI * 0.25).ok;
	assert turned.vertexCount() == 9 && turned.triangleCount() == 8;
	assert turned.indexAt(21) == 7 && turned.indexAt(22) == 8 && turned.indexAt(23) == 0;
	const start = positionAt(turned, 0);
	assert approx(start.x, Math.cos(PI * 0.25) as float32);
	assert approx(start.z, Math.sin(PI * 0.25) as float32);
	let omitted = MeshData.withUvs();
	let explicit = MeshData.withUvs();
	assert addDisc(omitted, 2.0, WHITE, 8).ok;
	assert addDisc(explicit, 2.0, WHITE, 8, 0.0, 6.283185307179586).ok;
	assert sameLanes(omitted.vertices, explicit.vertices) && sameIndices(omitted, explicit);
}

test "a disc sector with no or too much sweep refuses before writing" {
	for (const length of [0.0, -1.0, 7.0, NaN as float32, Infinity as float32]) {
		let data = MeshData.empty();
		const refused = addDisc(data, 1.0, WHITE, 8, 0.0, length as float32);
		assert !refused.ok;
		if (!refused.ok) { assert refused.error == MeshError.DiscParameters; }
		assert untouched(data);
	}
	for (const start of [NaN as float32, Infinity as float32]) {
		let data = MeshData.empty();
		assert !addDisc(data, 1.0, WHITE, 8, start as float32).ok;
		assert untouched(data);
	}
}

test "capsules along x y and z carry the source vertices normals and order" {
	let alongX = MeshData.empty();
	let alongY = MeshData.empty();
	let alongZ = MeshData.empty();
	assert addCapsuleX(alongX, 1.0, 2.0, WHITE, 3).ok;
	assert addCapsuleY(alongY, 1.0, 2.0, WHITE, 3).ok;
	assert addCapsuleZ(alongZ, 1.0, 2.0, WHITE, 3).ok;
	assert matchesAt(alongX, CAPSULE_X_POSITIONS, 0);
	assert matchesAt(alongX, CAPSULE_X_NORMALS, 3);
	assert matchesAt(alongY, CAPSULE_Y_POSITIONS, 0);
	assert matchesAt(alongY, CAPSULE_Y_NORMALS, 3);
	assert matchesAt(alongZ, CAPSULE_Z_POSITIONS, 0);
	assert matchesAt(alongZ, CAPSULE_Z_NORMALS, 3);
	assert indicesMatch(alongX, CAPSULE_INDICES);
	assert indicesMatch(alongY, CAPSULE_INDICES);
	assert indicesMatch(alongZ, CAPSULE_INDICES);
	assert frontFacing(alongX) && frontFacing(alongY) && frontFacing(alongZ);
	assert approx(alongX.bounds.min.x, -1.75) && approx(alongX.bounds.max.x, 1.75);
	assert approx(alongZ.bounds.min.z, -1.75) && approx(alongZ.bounds.max.z, 1.75);
	assert approx(alongZ.bounds.max.y, 1.0) && approx(alongX.bounds.max.y, 1.0);
}

test "capsules along x and z refuse what the vertical one refuses" {
	for (const segments of [-1, 2, 2147483647]) {
		let data = MeshData.empty();
		assert !addCapsuleX(data, 1.0, 2.0, WHITE, segments).ok;
		assert !addCapsuleZ(data, 1.0, 2.0, WHITE, segments).ok;
		assert untouched(data);
	}
	let textured = MeshData.withUvs();
	const refused = addCapsuleZ(textured, 1.0, 2.0, WHITE, 8);
	assert !refused.ok;
	if (!refused.ok) { assert refused.error == MeshError.UvMismatch; }
	let invalid = MeshData.empty();
	assert !addCapsuleX(invalid, 0.0, 2.0, WHITE, 8).ok;
	assert !addCapsuleZ(invalid, 1.0, -1.0, WHITE, 8).ok;
	assert untouched(textured) && untouched(invalid);
}

test "a uniform uv cube spans each face by its world size times the scale" {
	for (const centered of [false, true]) {
		let whole = MeshData.withUvs();
		let uniform = MeshData.withUvs();
		const size = vec3(2.0, 3.0, 4.0);
		assert addTexturedCube(whole, size, centered, WHITE).ok;
		assert addUniformTexturedCube(uniform, size, centered, WHITE, 0.5).ok;
		assert sameIndices(whole, uniform) && uniform.vertexCount() == 24;
		const width: int32 = uniform.stride();
		const spans: Vec<float32> = [1.0, 1.5, 2.0, 1.5, 1.0, 1.5, 2.0, 1.5, 1.0, 2.0, 1.0, 2.0];
		for (let i = 0; i < 24; i++) {
			const at: int32 = i * width;
			for (const k of [0, 1, 2, 3, 4, 5, 8, 9, 10, 11]) {
				assert uniform.vertices[at + k] == whole.vertices[at + k];
			}
			const face: int32 = i / 4;
			assert uniform.vertices[at + 6] == whole.vertices[at + 6] * spans[face * 2];
			assert uniform.vertices[at + 7] == whole.vertices[at + 7] * spans[face * 2 + 1];
		}
		assert uniform.vertices[3 * width + 7] == 0.0;
	}
	let unit = MeshData.withUvs();
	let whole = MeshData.withUvs();
	assert addUniformTexturedCube(unit, vec3(1.0, 1.0, 1.0), true, WHITE).ok;
	assert addTexturedCube(whole, vec3(1.0, 1.0, 1.0), true, WHITE).ok;
	assert sameLanes(unit.vertices, whole.vertices);
}

test "a uniform uv cube refuses a bad scale an overflowing span or a lit receiver" {
	for (const scale of [0.0, -1.0, NaN as float32, Infinity as float32]) {
		let data = MeshData.withUvs();
		const refused = addUniformTexturedCube(data, vec3(1.0, 1.0, 1.0), false, WHITE,
			scale as float32);
		assert !refused.ok;
		if (!refused.ok) { assert refused.error == MeshError.UvScaleParameters; }
		assert untouched(data);
	}
	let huge = MeshData.withUvs();
	const overflow = addUniformTexturedCube(huge, vec3(3.0e38, 1.0, 1.0), false, WHITE, 10.0);
	assert !overflow.ok;
	if (!overflow.ok) { assert overflow.error == MeshError.UvRange; }
	let lit = MeshData.empty();
	const mismatch = addUniformTexturedCube(lit, vec3(1.0, 1.0, 1.0), false, WHITE);
	assert !mismatch.ok;
	if (!mismatch.ok) { assert mismatch.error == MeshError.UvMismatch; }
	assert untouched(huge) && untouched(lit);
}

test "a non-uniform scale gives the ellipsoid its true normals" {
	let data = MeshData.empty();
	assert addSphere(data, 1.0, WHITE, 8, 6).ok;
	const stretch: Mat4 = scaling(3.0, 1.0, 0.5);
	let directional = 0;
	for (let i = 0; i < data.vertexCount(); i++) {
		const n = normalAt(data, i).transformDirection(stretch).normalized();
		const p = positionAt(data, i);
		const t = vec3(p.x * 3.0, p.y, p.z * 0.5);
		const truth = vec3(t.x / 9.0, t.y, t.z * 4.0).normalized();
		if (!approx(n.dot(truth), 1.0)) { directional++; }
	}
	assert directional > 0;
	assert transform(data, stretch).ok;
	for (let i = 0; i < data.vertexCount(); i++) {
		const p = positionAt(data, i);
		const truth = vec3(p.x / 9.0, p.y, p.z * 4.0).normalized();
		const n = normalAt(data, i);
		assert approx(n.x, truth.x) && approx(n.y, truth.y) && approx(n.z, truth.z);
		assert approx(p.x * p.x / 9.0 + p.y * p.y + p.z * p.z * 4.0, 1.0);
	}
	assert approx(data.bounds.max.x, 3.0) && approx(data.bounds.min.z, -0.5);
	assert frontFacing(data);
}

test "a rigid transform moves positions bounds normals and tangents together" {
	let data = MeshData.withUvs();
	assert addTexturedCube(data, vec3(2.0, 2.0, 2.0), true, WHITE).ok;
	assert addTangents(data).ok;
	assert data.stride() == LIT_TEXTURED_TANGENT_VERTEX_STRIDE;
	let before = data.copy();
	const turn: Mat4 = rotationY(PI * 0.5) * translation(10.0, 0.0, 0.0);
	assert transform(data, turn).ok;
	const width: int32 = data.stride();
	for (let i = 0; i < data.vertexCount(); i++) {
		const at: int32 = i * width;
		const p = positionAt(before, i) * turn;
		const q = positionAt(data, i);
		assert approx(p.x, q.x) && approx(p.y, q.y) && approx(p.z, q.z);
		const tangent = vec3(data.vertices[at + 12], data.vertices[at + 13],
			data.vertices[at + 14]);
		assert approx(tangent.length(), 1.0) && approx(tangent.dot(normalAt(data, i)), 0.0);
		assert data.vertices[at + 15] == before.vertices[at + 15];
		for (const k of [6, 7, 8, 9, 10, 11]) {
			assert data.vertices[at + k] == before.vertices[at + k];
		}
	}
	assert approx(data.bounds.min.x, 9.0) && approx(data.bounds.max.x, 11.0);
	assert sameIndices(data, before) && frontFacing(data);
}

test "a mirroring transform reverses winding and the bitangent sign" {
	let data = MeshData.withUvs();
	assert addTexturedCube(data, vec3(1.0, 2.0, 3.0), false, WHITE).ok;
	assert addTangents(data).ok;
	let before = data.copy();
	assert transform(data, scaling(-1.0, 1.0, 1.0)).ok;
	assert frontFacing(data);
	const width: int32 = data.stride();
	for (let i = 0; i < data.vertexCount(); i++) {
		assert data.vertices[i * width + 15] == -before.vertices[i * width + 15];
		assert approx(normalAt(data, i).x, -normalAt(before, i).x);
	}
	for (let t = 0; t < data.triangleCount(); t++) {
		assert data.indexAt(t * 3) == before.indexAt(t * 3);
		assert data.indexAt(t * 3 + 1) == before.indexAt(t * 3 + 2);
	}
	let loose = MeshData.empty();
	const up = vec3(0.0, 1.0, 0.0);
	assert addVertex(loose, vec3(0.0, 0.0, 0.0), up, WHITE).ok;
	assert addVertex(loose, vec3(0.0, 0.0, 1.0), up, WHITE).ok;
	assert addVertex(loose, vec3(1.0, 0.0, 0.0), up, WHITE).ok;
	assert frontFacing(loose);
	assert transform(loose, scaling(1.0, 1.0, -1.0)).ok;
	assert frontFacing(loose) && approx(positionAt(loose, 1).x, 1.0);
}

test "a singular projective non-finite or overflowing transform leaves the mesh alone" {
	let data = MeshData.empty();
	assert addSphere(data, 2.0, WHITE, 8, 6).ok;
	let before = data.copy();
	const projective: Mat4 = { ...scaling(1.0, 1.0, 1.0), m14: 1.0 };
	const drifting: Mat4 = { ...scaling(1.0, 1.0, 1.0), m41: NaN as float32 };
	for (const bad of [scaling(0.0, 1.0, 1.0), projective, drifting,
		scaling(NaN as float32, 1.0, 1.0)]) {
		const refused = transform(data, bad);
		assert !refused.ok;
		if (!refused.ok) { assert refused.error == MeshError.TransformParameters; }
	}
	const overflow = transform(data, scaling(3.0e38, 1.0, 1.0));
	assert !overflow.ok;
	if (!overflow.ok) { assert overflow.error == MeshError.PositionRange; }
	assert sameLanes(data.vertices, before.vertices) && sameIndices(data, before);
	assert approx(data.bounds.max.x, before.bounds.max.x);
}
