import { Groups, build4RuleGroups } from "./mikkTangents/groups";
import { TSpace, degenEpilogue, generateTSpaces } from "./mikkTangents/tangentSpaces";
import {
	degenPrologue, initTriInfo, markDegenerates, newTriInfos,
} from "./mikkTangents/triangles";
import { ATTRIBUTE_STRIDE } from "./mikkTangents/vectors";
import { weldVertices } from "./mikkTangents/weld";

// MikkTSpace (Morten S. Mikkelsen, 2011, zlib licence: mmikk/MikkTSpace 3e895b49) specialised to
// a mesh of triangles with one UV set, in the order and float32 arithmetic of mikktspace.c, so
// the tangents match the C bit for bit. A face is always a triangle, so the quad paths of the
// original (the diagonal choice, QUAD_ONE_DEGEN_TRI, the forced quad orientation) are absent;
// the C returned 0 when an allocation failed, which has no counterpart here.

function generateTangentCorners(
	attributes: Readonly<Span<float32>>,
	faceCount: int32,
	corners: Span<float32>,
): void {
	let tris = newTriInfos(faceCount);
	let triList: Vec<int32> = new Array(faceCount * 3);
	for (let f = 0; f < faceCount; f++) {
		tris.orgFace[f] = f;
		tris.flags[f] = 0;
		for (let v = 0; v < 3; v++) { triList[f * 3 + v] = (f << 2) | v; }
	}

	weldVertices(triList, attributes, faceCount);

	const degenerates = markDegenerates(tris, triList, attributes, faceCount);
	const goodCount = faceCount - degenerates;
	degenPrologue(tris, triList, goodCount, faceCount);
	initTriInfo(tris, triList, attributes, goodCount);

	let groups: Groups = {
		start: [],
		count: [],
		representative: [],
		orient: [],
		members: new Array(goodCount * 3),
	};
	const activeGroups = build4RuleGroups(tris, groups, triList, goodCount);

	let tspaces: Vec<TSpace> = [];
	for (let t = 0; t < faceCount * 3; t++) {
		tspaces.push({
			vOs: { x: 1.0, y: 0.0, z: 0.0 },
			magS: 1.0,
			vOt: { x: 0.0, y: 1.0, z: 0.0 },
			magT: 1.0,
			counter: 0,
			orient: false,
		});
	}

	const thresholdRadians: float32 = (180.0 * (Math.PI as float32)) / 180.0;
	const thresCos = Math.cos(thresholdRadians as float64) as float32;
	generateTSpaces(tspaces, tris, groups, activeGroups, triList, thresCos, attributes);
	degenEpilogue(tspaces, tris, triList, goodCount, faceCount);

	for (let at = 0; at < faceCount * 3; at++) {
		const space = tspaces[at];
		corners[at * 4] = space.vOs.x;
		corners[at * 4 + 1] = space.vOs.y;
		corners[at * 4 + 2] = space.vOs.z;
		corners[at * 4 + 3] = space.orient ? -1.0 : 1.0;
	}
}

function fillAttributes(
	vertices: Readonly<Span<float32>>,
	stride: int32,
	cornerVertex: Readonly<Span<int32>>,
): Vec<float32> {
	let attributes: Vec<float32> = new Array(cornerVertex.length * ATTRIBUTE_STRIDE);
	for (let c = 0; c < cornerVertex.length; c++) {
		for (let k = 0; k < ATTRIBUTE_STRIDE; k++) {
			attributes[c * ATTRIBUTE_STRIDE + k] = vertices[cornerVertex[c] * stride + k];
		}
	}
	return attributes;
}

function checkedCornerCount(
	vertexFloats: int32,
	stride: int32,
	indexCount: int32,
	cornerFloats: int32,
): int32 {
	if (stride < 8 || vertexFloats % stride != 0 || cornerFloats % 12 != 0) {
		throw new Error("mikkTangents: the vertex stride or the corner count is invalid");
	}
	const cornerCount = cornerFloats / 4;
	const available = indexCount > 0 ? indexCount : vertexFloats / stride;
	if (cornerCount > available) { throw new Error("mikkTangents: more corners than indices"); }
	return cornerCount;
}

// Writes, per triangle corner c (vertex indices[c], or c itself with no indices), the tangent
// xyz and the negated MikkTSpace sign into corners[c * 4..]. A vertex is position 3, normal 3,
// uv 2, then whatever else, `stride` floats apart.
export function mikkTangents(
	vertices: Readonly<Span<float32>>,
	stride: int32,
	indices: Readonly<Span<uint16>>,
	corners: Span<float32>,
): void {
	const cornerCount = checkedCornerCount(
		vertices.length as int32, stride, indices.length as int32, corners.length as int32,
	);
	if (cornerCount == 0) { return; }
	const vertexCount = (vertices.length as int32) / stride;
	let cornerVertex: Vec<int32> = new Array(cornerCount);
	for (let c = 0; c < cornerCount; c++) {
		const vertex = indices.length > 0 ? (indices[c] as int32) : c;
		if (vertex >= vertexCount) { throw new Error("mikkTangents: an index is out of range"); }
		cornerVertex[c] = vertex;
	}
	generateTangentCorners(
		fillAttributes(vertices, stride, cornerVertex), cornerCount / 3, corners,
	);
}

export function mikkTangents32(
	vertices: Readonly<Span<float32>>,
	stride: int32,
	indices: Readonly<Span<uint32>>,
	corners: Span<float32>,
): void {
	const cornerCount = checkedCornerCount(
		vertices.length as int32, stride, indices.length as int32, corners.length as int32,
	);
	if (cornerCount == 0) { return; }
	const vertexCount = (vertices.length as int32) / stride;
	let cornerVertex: Vec<int32> = new Array(cornerCount);
	for (let c = 0; c < cornerCount; c++) {
		const index = indices.length > 0 ? indices[c] : (c as uint32);
		if (index >= (vertexCount as uint32)) {
			throw new Error("mikkTangents: an index is out of range");
		}
		cornerVertex[c] = index as int32;
	}
	generateTangentCorners(
		fillAttributes(vertices, stride, cornerVertex), cornerCount / 3, corners,
	);
}
