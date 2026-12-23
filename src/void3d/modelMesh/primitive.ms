import { floatBits, floatOfBits } from "../../void2d/floatBits";
import { mikkTangents } from "../mikkTangents";
import { Fields, ModelDocument } from "../modelDocument";
import { real3 } from "../modelMath";
import { ModelMesh, ModelUvs, PrimitiveLook, UvPlace } from "./mesh";
import { pushUnit } from "./normals";
import { triangulate } from "./triangulate";
import { VertexRows } from "./vertexRows";
import { jsonArray, jsonInt } from "std/serialize/json/builder";
import { JsonValue } from "std/serialize/json/types";

function placedUv(uvs: Readonly<Span<float32>>, corner: int32, place: UvPlace, axis: int32): float32 {
	if (uvs.length == 0) { return 0.0; }
	const u = uvs[corner * 2] as float64;
	const v = uvs[corner * 2 + 1] as float64;
	return (axis == 0 ? place.xx * u + place.xy * v + place.x : 1.0 - (place.yx * u + place.yy * v + place.y)) as float32;
}

// Of -0 and 0 alike, which draw the same.
function bitsOf(value: float32): uint32 { return floatBits(value == 0.0 ? 0.0 : value); }

// The glTF primitive that draws `faces`, or null when they hold no triangle.
export function primitiveOf(document: ModelDocument, mesh: ModelMesh, faces: Readonly<Span<int32>>, look: PrimitiveLook): JsonValue | null {
	let corners: Vec<int32> = [];
	for (const face of faces) { triangulate(mesh, face, corners); }
	const count = corners.length as int32;
	if (count == 0) { return null; }
	const sign: float32 = look.mirrored ? -1.0 : 1.0;
	if (look.mirrored) {
		for (let i = 0; i < count; i += 3) {
			const second = corners[i + 1];
			corners[i + 1] = corners[i + 2];
			corners[i + 2] = second;
		}
	}
	const none: ModelUvs = { name: "", uvs: [] };
	const uvs = look.uvSet < (mesh.uvSets.length as int32) ? mesh.uvSets[look.uvSet] : none;
	const withUvs = look.textured || uvs.uvs.length > 0;
	const withSecond = look.secondUvSet >= 0;
	const second = withSecond && look.secondUvSet < (mesh.uvSets.length as int32) ? mesh.uvSets[look.secondUvSet] : none;
	const withColours = mesh.colours.length > 0;
	let tangents: Vec<float32> = [];
	if (look.tangents) { tangents = cornerTangents(mesh, uvs.uvs, corners, look, sign); }

	const width: int32 = 1 + 3 + (withUvs ? 2 : 0) + (withSecond ? 2 : 0) + (withColours ? 4 : 0) + (look.tangents ? 4 : 0);
	const rows = new VertexRows(width);
	let row: Vec<uint32> = new Array(width);
	let indices: Vec<int32> = new Array(count);
	for (let i = 0; i < count; i++) {
		const corner = corners[i];
		let at: int32 = 0;
		row[at++] = mesh.corners[corner] as uint32;
		for (let axis = 0; axis < 3; axis++) { row[at++] = bitsOf(mesh.normals[corner * 3 + axis] * sign); }
		if (withUvs) {
			for (let axis = 0; axis < 2; axis++) { row[at++] = bitsOf(placedUv(uvs.uvs, corner, look.place, axis)); }
		}
		if (withSecond) {
			for (let axis = 0; axis < 2; axis++) { row[at++] = bitsOf(placedUv(second.uvs, corner, look.secondPlace, axis)); }
		}
		if (withColours) {
			for (let part = 0; part < 4; part++) { row[at++] = bitsOf(mesh.colours[corner * 4 + part]); }
		}
		if (look.tangents) {
			for (let part = 0; part < 4; part++) { row[at++] = bitsOf(tangents[i * 4 + part]); }
		}
		indices[i] = rows.indexOf(row);
	}
	return written(document, mesh, look, rows, width, indices, sign, withUvs, withColours);
}

// Per corner of the triangles, xyz and the bitangent's sign; a morphed mesh with a normal map brings
// them, since the decoder does not make them for one.
function cornerTangents(
	mesh: ModelMesh, uvs: Readonly<Span<float32>>, corners: Readonly<Span<int32>>, look: PrimitiveLook, sign: float32,
): Vec<float32> {
	let flat: Vec<float32> = [];
	for (const corner of corners) {
		const point = mesh.corners[corner] * 3;
		for (let axis = 0; axis < 3; axis++) { flat.push(mesh.points[point + axis] * sign); }
		for (let axis = 0; axis < 3; axis++) { flat.push(mesh.normals[corner * 3 + axis] * sign); }
		for (let axis = 0; axis < 2; axis++) { flat.push(placedUv(uvs, corner, look.place, axis)); }
	}
	let tangents: Vec<float32> = new Array((corners.length as int32) * 4);
	mikkTangents(flat, 8, [], tangents);
	let safe: Vec<float32> = [];
	for (let i = 0; i < (corners.length as int32); i++) {
		pushUnit(safe, real3(tangents[i * 4] as float64, tangents[i * 4 + 1] as float64, tangents[i * 4 + 2] as float64), real3(1.0, 0.0, 0.0));
		safe.push(tangents[i * 4 + 3] < 0.0 ? -1.0 : 1.0);
	}
	return safe;
}

function written(
	document: ModelDocument, mesh: ModelMesh, look: PrimitiveLook, rows: VertexRows, width: int32,
	indices: Readonly<Span<int32>>, sign: float32, withUvs: boolean, withColours: boolean,
): JsonValue {
	const count = rows.count();
	let points: Vec<int32> = new Array(count);
	let positions: Vec<float32> = [];
	for (let vertex = 0; vertex < count; vertex++) {
		points[vertex] = rows.words[vertex * width] as int32;
		for (let axis = 0; axis < 3; axis++) { positions.push(mesh.points[points[vertex] * 3 + axis] * sign); }
	}
	const attributes = new Fields().set("POSITION", jsonInt(document.floats(positions, "VEC3", 3) as int64));
	let from: int32 = 1;
	attributes.set("NORMAL", jsonInt(column(document, rows, width, from, 3, "VEC3") as int64));
	from += 3;
	if (withUvs) {
		attributes.set("TEXCOORD_0", jsonInt(column(document, rows, width, from, 2, "VEC2") as int64));
		from += 2;
	}
	if (look.secondUvSet >= 0) {
		attributes.set("TEXCOORD_1", jsonInt(column(document, rows, width, from, 2, "VEC2") as int64));
		from += 2;
	}
	if (withColours) {
		attributes.set("COLOR_0", jsonInt(column(document, rows, width, from, 4, "VEC4") as int64));
		from += 4;
	}
	if (look.tangents) { attributes.set("TANGENT", jsonInt(column(document, rows, width, from, 4, "VEC4") as int64)); }
	if (mesh.joints.length > 0) { influences(document, mesh, points, attributes); }
	const fields = new Fields()
		.set("attributes", attributes.json())
		.set("indices", jsonInt(document.indices(indices) as int64))
		.set("material", jsonInt(look.material as int64));
	if (mesh.shapes.length > 0) { fields.set("targets", targetsOf(document, mesh, points, sign)); }
	return fields.json();
}

function column(document: ModelDocument, rows: VertexRows, width: int32, from: int32, parts: int32, shape: string): int32 {
	let values: Vec<float32> = [];
	for (let vertex = 0; vertex < rows.count(); vertex++) {
		for (let part = 0; part < parts; part++) { values.push(floatOfBits(rows.words[vertex * width + from + part])); }
	}
	return document.floats(values, shape, parts);
}

function influences(document: ModelDocument, mesh: ModelMesh, points: Readonly<Span<int32>>, attributes: Fields): void {
	let joints: Vec<int32> = [];
	let weights: Vec<float32> = [];
	for (const point of points) {
		for (let i = 0; i < 4; i++) {
			joints.push(mesh.joints[point * 4 + i]);
			weights.push(mesh.weights[point * 4 + i]);
		}
	}
	attributes.set("JOINTS_0", jsonInt(document.joints(joints) as int64));
	attributes.set("WEIGHTS_0", jsonInt(document.floats(weights, "VEC4", 4) as int64));
}

function targetsOf(document: ModelDocument, mesh: ModelMesh, points: Readonly<Span<int32>>, sign: float32): JsonValue {
	const targets: JsonValue[] = [];
	for (const shape of mesh.shapes) {
		const target = new Fields().set("POSITION", jsonInt(offsets(document, shape.points, points, sign) as int64));
		if (shape.normals.length > 0) { target.set("NORMAL", jsonInt(offsets(document, shape.normals, points, sign) as int64)); }
		targets.push(target.json());
	}
	return jsonArray(targets);
}

function offsets(document: ModelDocument, of: Readonly<Span<float32>>, points: Readonly<Span<int32>>, sign: float32): int32 {
	let values: Vec<float32> = [];
	for (const point of points) {
		for (let axis = 0; axis < 3; axis++) { values.push(of[point * 3 + axis] * sign); }
	}
	return document.floats(values, "VEC3", 3);
}
