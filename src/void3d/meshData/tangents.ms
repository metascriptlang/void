import { Vec3, vec3 } from "../../math/math3d";
import { mikkTangents, mikkTangents32 } from "../mikkTangents";
import { appendIndex, checkLitTextured } from "./append";
import {
	LIT_TEXTURED_TANGENT_VERTEX_STRIDE, LIT_TEXTURED_VERTEX_STRIDE, MAX_MESH_VERTICES, MeshData,
	MeshError,
} from "./mesh";

// h3d.prim.Polygon.addTangents' place, deriving the tangents glTF asks a loader to generate when
// a file has none (2.0 section 3.7.2.1): MikkTSpace per triangle corner, then welded back. Its
// header forbids averaging corners through the existing index list, so a vertex whose corners
// disagree is split, the copy appended and those corners re-pointed: three.js' de-indexed result
// with its duplicates shared. w is glTF's, the negated MikkTSpace sign (three.js negateSign, Bevy).
export function addTangents(ref data: MeshData): Result<int32, MeshError> {
	let sources: Vec<int32> = [];
	return addTangentsWithSources(data, sources);
}

export function addTangentsWithSources(
	ref data: MeshData,
	ref appendedSources: Vec<int32>,
): Result<int32, MeshError> {
	const _textured = try data.checkLitTextured();
	if (!data.validIndexStorage()) { return Result.err(MeshError.IndexStorage); }
	const count: int32 = data.vertexCount();
	const cornerCount: int32 = data.triangleCount() * 3;
	if (cornerCount > 0x7fffffff / 4) { return Result.err(MeshError.TooManyVertices); }
	for (let i = 0; i < data.indexCount(); i++) {
		if (data.indexAt(i) >= (count as uint32)) {
			return Result.err(MeshError.IndexOutOfRange);
		}
	}
	let corners: Vec<float32> = new Array(cornerCount * 4);
	data.mikkCorners(corners);
	const indexed: boolean = data.isIndexed();
	let tangents: Vec<float32> = new Array(count * 4);
	let filled: Vec<uint8> = new Array(count);
	let nextSplit: Vec<int32> = new Array(count);
	let sources: Vec<int32> = [];
	let remapped = MeshData.empty();
	if (data.wideIndices !== null) { remapped.wideIndices = []; }
	for (let corner = 0; corner < cornerCount; corner++) {
		const vertex: int32 = indexed ? (data.indexAt(corner) as int32) : corner;
		let at: int32 = vertex;
		if (filled[vertex] == 0) {
			filled[vertex] = 1;
			for (let k = 0; k < 4; k++) { tangents[vertex * 4 + k] = corners[corner * 4 + k]; }
		} else {
			while (!sameTangent(tangents, at, corners, corner) && nextSplit[at] != 0) {
				at = nextSplit[at] - 1;
			}
			if (!sameTangent(tangents, at, corners, corner)) {
				const split: int32 = count + (sources.length as int32);
				if (split >= MAX_MESH_VERTICES / LIT_TEXTURED_TANGENT_VERTEX_STRIDE) {
					return Result.err(MeshError.TooManyVertices);
				}
				nextSplit[at] = split + 1;
				nextSplit.push(0);
				sources.push(vertex);
				for (let k = 0; k < 4; k++) { tangents.push(corners[corner * 4 + k]); }
				at = split;
			}
		}
		if (indexed) { appendIndex(remapped, at as uint32); }
	}
	for (let i = 0; i < count; i++) {
		if (filled[i] != 0) { continue; }
		const base: int32 = i * LIT_TEXTURED_VERTEX_STRIDE;
		const normal: Vec3 =
			vec3(data.vertices[base + 3], data.vertices[base + 4], data.vertices[base + 5]);
		const along: Vec3 = orthogonalTangent(normal, vec3(0.0, 0.0, 0.0));
		tangents[i * 4] = along.x;
		tangents[i * 4 + 1] = along.y;
		tangents[i * 4 + 2] = along.z;
		tangents[i * 4 + 3] = 1.0;
	}
	if (indexed) {
		for (let i = cornerCount; i < data.indexCount(); i++) {
			appendIndex(remapped, data.indexAt(i));
		}
	}
	const total: int32 = try interleaveTangents(data, tangents, sources);
	if (indexed) {
		data.indices = move remapped.indices;
		data.wideIndices = move remapped.wideIndices;
	}
	appendedSources = move sources;
	return Result.ok(total);
}

function mikkCorners(this data: Readonly<MeshData>, corners: Span<float32>): void {
	if (data.wideIndices !== null) {
		mikkTangents32(data.vertices, LIT_TEXTURED_VERTEX_STRIDE, data.wideIndices, corners);
		return;
	}
	mikkTangents(data.vertices, LIT_TEXTURED_VERTEX_STRIDE, data.indices, corners);
}

function sameTangent(
	tangents: Readonly<Span<float32>>,
	vertex: int32,
	corners: Readonly<Span<float32>>,
	corner: int32,
): boolean {
	for (let k = 0; k < 4; k++) {
		if (tangents[vertex * 4 + k] != corners[corner * 4 + k]) { return false; }
	}
	return true;
}

// The same closing step with the tangents a file carries (glTF's TANGENT: xyz and w, four floats
// per vertex, in vertex order) instead of the ones addTangents derives.
export function addGivenTangents(
	ref data: MeshData,
	tangents: Readonly<Span<float32>>,
): Result<int32, MeshError> {
	const _textured = try data.checkLitTextured();
	if ((tangents.length as int32) != data.vertexCount() * 4) {
		return Result.err(MeshError.TangentCount);
	}
	return interleaveTangents(data, tangents, []);
}

// Each vertex followed by its tangent; a vertex past the original count is a copy of its source.
function interleaveTangents(
	ref data: MeshData,
	tangents: Readonly<Span<float32>>,
	sources: Readonly<Span<int32>>,
): Result<int32, MeshError> {
	const count: int32 = data.vertexCount();
	const total: int32 = count + (sources.length as int32);
	if (total > MAX_MESH_VERTICES / LIT_TEXTURED_TANGENT_VERTEX_STRIDE) {
		return Result.err(MeshError.TooManyVertices);
	}
	let vertices: Vec<float32> = [];
	for (let i = 0; i < total; i++) {
		const source: int32 = i < count ? i : sources[i - count];
		const base: int32 = source * LIT_TEXTURED_VERTEX_STRIDE;
		for (let k = 0; k < LIT_TEXTURED_VERTEX_STRIDE; k++) {
			vertices.push(data.vertices[base + k]);
		}
		for (let k = 0; k < 4; k++) { vertices.push(tangents[i * 4 + k]); }
	}
	data.vertices = vertices;
	data.hasTangents = true;
	return Result.ok(total);
}

// Gram-Schmidt against the normal; a vertex no triangle gave a direction takes any unit vector
// perpendicular to its normal.
function orthogonalTangent(normal: Vec3, tangent: Vec3): Vec3 {
	const along: Vec3 = tangent - normal.scaled(normal.dot(tangent));
	if (along.lengthSquared() > 1e-12) { return along.normalized(); }
	const axis: Vec3 = normal.x * normal.x < 0.5 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	return (axis - normal.scaled(normal.dot(axis))).normalized();
}
