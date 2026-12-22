// Polygons over shared points, as OBJ and FBX write a mesh, turned into glTF primitives: cut into
// triangles as ufbx cuts them (ufbx_catch_triangulate_face, ufbx.c:32385-32470 of Godot @e7cfa294,
// with plain ear clipping for ufbx's search tree), and a vertex for each corner that differs.

import { floatBits, floatOfBits } from "../void2d/floatBits";
import { Fields, ModelDocument } from "./modelDocument";
import { mikkTangents } from "./mikkTangents";
import { crossed, dotted, lengthOf, minus, plus, Real3, real3, scaled, ZERO3 } from "./modelMath";
import { jsonArray, jsonInt } from "std/serialize/json/builder";
import { JsonValue } from "std/serialize/json/types";

// What a morph adds: xyz per point, and to the normals too when the file says.
export interface ModelShape {
	points: Vec<float32>;
	normals: Vec<float32>;
}

// Per corner with v up.
export interface ModelUvs {
	name: string;
	uvs: Vec<float32>;
}

export interface ModelMesh {
	// xyz per point.
	points: Vec<float32>;
	// The first corner of each face, then how many corners there are.
	faces: Vec<int32>;
	// The point of each corner.
	corners: Vec<int32>;
	// xyz per corner, unit length.
	normals: Vec<float32>;
	uvSets: ModelUvs[];
	// Linear rgba per corner, or none.
	colours: Vec<float32>;
	// Four per point, or none.
	joints: Vec<int32>;
	weights: Vec<float32>;
	shapes: ModelShape[];
}

export function modelMesh(): ModelMesh {
	return {
		points: [], faces: [0], corners: [], normals: [], uvSets: [], colours: [], joints: [], weights: [],
		shapes: [],
	};
}

export function faceCount(this mesh: ModelMesh): int32 { return (mesh.faces.length as int32) - 1; }

// A texture's place on a surface: u' = xx u + xy v + x, v' = yx u + yy v + y, with v up.
export struct UvPlace {
	xx: float64;
	xy: float64;
	yx: float64;
	yy: float64;
	x: float64;
	y: float64;
}

export const UV_AS_WRITTEN: UvPlace = { xx: 1.0, xy: 0.0, yx: 0.0, yy: 1.0, x: 0.0, y: 0.0 };

export struct PrimitiveLook {
	material: int32;
	place: UvPlace;
	secondPlace: UvPlace;
	// The material draws a texture, so a mesh without coordinates samples it at 0, as three.js does.
	textured: boolean;
	// Which of the mesh's sets the first and the second coordinates are, the second -1 for none.
	uvSet: int32;
	secondUvSet: int32;
	tangents: boolean;
	// The mesh is drawn through its own reflection in the origin, so its triangles turn round.
	mirrored: boolean;
}

function pointOf(mesh: ModelMesh, corner: int32): Real3 {
	const at = mesh.corners[corner] * 3;
	return real3(mesh.points[at] as float64, mesh.points[at + 1] as float64, mesh.points[at + 2] as float64);
}

// Twice the face's area, along its normal.
export function areaOf(mesh: ModelMesh, face: int32): Real3 {
	const from = mesh.faces[face];
	const origin = pointOf(mesh, from);
	let area = ZERO3;
	for (let corner = from + 1; corner < mesh.faces[face + 1] - 1; corner++) {
		area = plus(area, crossed(minus(pointOf(mesh, corner), origin), minus(pointOf(mesh, corner + 1), origin)));
	}
	return area;
}

// Reflex corners are tried against each ear; past this many tries per corner the rest is cut as it comes.
const TRIES_PER_CORNER: int64 = 4096;

// Pushes the face's triangles, as corners of the mesh.
export function triangulate(mesh: ModelMesh, face: int32, ref into: Vec<int32>): void {
	const from = mesh.faces[face];
	const count = mesh.faces[face + 1] - from;
	if (count < 3) { return; }
	if (count == 3) { pushTriangle(into, from, from + 1, from + 2); return; }
	if (count == 4) { splitQuad(mesh, from, into); return; }
	clipEars(flattened(mesh, face), from, into);
}

function pushTriangle(ref into: Vec<int32>, a: int32, b: int32, c: int32): void {
	into.push(a);
	into.push(b);
	into.push(c);
}

function unit(v: Real3): Real3 {
	const length = lengthOf(v);
	return length > 0.0 ? scaled(v, 1.0 / length) : ZERO3;
}

// Along the shorter diagonal, unless that one folds the quad and the other does not.
function splitQuad(mesh: ModelMesh, from: int32, ref into: Vec<int32>): void {
	const p0 = pointOf(mesh, from);
	const p1 = pointOf(mesh, from + 1);
	const p2 = pointOf(mesh, from + 2);
	const p3 = pointOf(mesh, from + 3);
	const a = minus(p2, p0);
	const b = minus(p3, p1);
	const agreeA = dotted(unit(crossed(a, minus(p1, p0))), unit(crossed(a, minus(p0, p3))));
	const agreeB = dotted(unit(crossed(b, minus(p1, p0))), unit(crossed(b, minus(p2, p1))));
	const alongA = agreeA < 0.0 || agreeB < 0.0 ? agreeA >= agreeB : dotted(a, a) <= dotted(b, b);
	if (alongA) {
		pushTriangle(into, from, from + 1, from + 2);
		pushTriangle(into, from + 2, from + 3, from);
	} else {
		pushTriangle(into, from + 1, from + 2, from + 3);
		pushTriangle(into, from + 3, from, from + 1);
	}
}

// xy per corner on the plane the face lies nearest to, turned so the face runs counter-clockwise.
function flattened(mesh: ModelMesh, face: int32): Vec<float64> {
	const area = areaOf(mesh, face);
	const alongX = Math.abs(area.x);
	const alongY = Math.abs(area.y);
	const alongZ = Math.abs(area.z);
	const drop: int32 = alongX > alongY && alongX > alongZ ? 0 : (alongY > alongZ ? 1 : 2);
	const facing = drop == 0 ? area.x : (drop == 1 ? area.y : area.z);
	const sign: float64 = facing < 0.0 ? -1.0 : 1.0;
	let flat: Vec<float64> = [];
	for (let corner = mesh.faces[face]; corner < mesh.faces[face + 1]; corner++) {
		const p = pointOf(mesh, corner);
		flat.push(drop == 0 ? p.y : (drop == 1 ? p.z : p.x));
		flat.push((drop == 0 ? p.z : (drop == 1 ? p.x : p.y)) * sign);
	}
	return flat;
}

function turnsLeft(flat: Readonly<Span<float64>>, a: int32, b: int32, c: int32): float64 {
	return (flat[b * 2] - flat[a * 2]) * (flat[c * 2 + 1] - flat[a * 2 + 1])
		- (flat[b * 2 + 1] - flat[a * 2 + 1]) * (flat[c * 2] - flat[a * 2]);
}

function sharesPlace(flat: Readonly<Span<float64>>, a: int32, b: int32): boolean {
	return flat[a * 2] == flat[b * 2] && flat[a * 2 + 1] == flat[b * 2 + 1];
}

function covers(flat: Readonly<Span<float64>>, a: int32, b: int32, c: int32, p: int32): boolean {
	if (sharesPlace(flat, a, p) || sharesPlace(flat, b, p) || sharesPlace(flat, c, p)) { return false; }
	return turnsLeft(flat, a, b, p) >= 0.0 && turnsLeft(flat, b, c, p) >= 0.0 && turnsLeft(flat, c, a, p) >= 0.0;
}

function clipEars(flat: Readonly<Span<float64>>, from: int32, ref into: Vec<int32>): void {
	const count = (flat.length as int32) / 2;
	let next: Vec<int32> = new Array(count);
	let previous: Vec<int32> = new Array(count);
	for (let i = 0; i < count; i++) {
		next[i] = i + 1 < count ? i + 1 : 0;
		previous[i] = i > 0 ? i - 1 : count - 1;
	}
	let tries: int64 = (count as int64) * TRIES_PER_CORNER;
	let left = count;
	let at: int32 = 0;
	let passed: int32 = 0;
	while (left > 3) {
		const a = previous[at];
		const c = next[at];
		let ear = passed >= left;
		if (!ear && turnsLeft(flat, a, at, c) > 0.0) {
			ear = true;
			for (let p = next[c]; p != a && tries > 0; p = next[p]) {
				tries--;
				if (turnsLeft(flat, previous[p], p, next[p]) <= 0.0 && covers(flat, a, at, c, p)) {
					ear = false;
					break;
				}
			}
		}
		if (ear) {
			pushTriangle(into, from + a, from + at, from + c);
			next[a] = c;
			previous[c] = a;
			left--;
			passed = 0;
			at = next[c];
		} else {
			passed++;
			at = c;
		}
	}
	pushTriangle(into, from + previous[at], from + at, from + next[at]);
}

// Which faces a normal is shared across: those that meet at an edge and hold the same group, or share
// a bit of it when groups are masks, or whose edge is marked smooth. Neither given leaves every face flat.
export struct Smoothing {
	// Per face, 0 for none.
	groups: Vec<int32>;
	masks: boolean;
	// Per corner: 1 when the edge from it to the next corner is smooth.
	edges: Vec<uint8>;
}

function edgeKey(mesh: ModelMesh, corner: int32, next: int32): uint64 {
	const a = mesh.corners[corner];
	const b = mesh.corners[next];
	return ((Math.min(a, b) as uint64) << 32) | (Math.max(a, b) as uint64);
}

function rootOf(ref roots: Vec<int32>, corner: int32): int32 {
	let at = corner;
	while (roots[at] != at) {
		roots[at] = roots[roots[at]];
		at = roots[at];
	}
	return at;
}

function join(ref roots: Vec<int32>, a: int32, b: int32): void {
	const root = rootOf(roots, a);
	roots[root] = rootOf(roots, b);
}

function sameGroup(smoothing: Smoothing, face: int32, other: int32): boolean {
	const a = smoothing.groups[face];
	const b = smoothing.groups[other];
	return smoothing.masks ? (a & b) != 0 : a != 0 && a == b;
}

function smoothEdges(mesh: ModelMesh, smoothing: Smoothing): Map<uint64, boolean> {
	const smooth = new Map<uint64, boolean>();
	if (smoothing.edges.length == 0) { return smooth; }
	for (let face = 0; face < mesh.faceCount(); face++) {
		const from = mesh.faces[face];
		const to = mesh.faces[face + 1];
		for (let corner = from; corner < to; corner++) {
			if (smoothing.edges[corner] != 0) { smooth.set(edgeKey(mesh, corner, corner + 1 < to ? corner + 1 : from), true); }
		}
	}
	return smooth;
}

// xyz per corner: the faces around the point that are smooth with the corner's own, each by its area.
export function smoothedNormals(mesh: ModelMesh, smoothing: Smoothing): Vec<float32> {
	const cornerCount = mesh.corners.length as int32;
	const byEdge = smoothing.edges.length > 0;
	const byGroup = smoothing.groups.length > 0;
	const smooth = smoothEdges(mesh, smoothing);
	let roots: Vec<int32> = new Array(cornerCount);
	let faceOf: Vec<int32> = new Array(cornerCount);
	const firstOn = new Map<uint64, int32>();
	for (let corner = 0; corner < cornerCount; corner++) { roots[corner] = corner; }
	for (let face = 0; face < mesh.faceCount(); face++) {
		const from = mesh.faces[face];
		const to = mesh.faces[face + 1];
		for (let corner = from; corner < to; corner++) {
			faceOf[corner] = face;
			if (!byEdge && !byGroup) { continue; }
			const next = corner + 1 < to ? corner + 1 : from;
			const key = edgeKey(mesh, corner, next);
			const other = firstOn.get(key);
			if (other === null) { firstOn.set(key, corner); continue; }
			const shared = byEdge ? smooth.has(key) : sameGroup(smoothing, face, faceOf[other]);
			// A neighbour that runs the edge the same way faces the other side.
			if (!shared || mesh.corners[other] == mesh.corners[corner]) { continue; }
			const otherNext = other + 1 < mesh.faces[faceOf[other] + 1] ? other + 1 : mesh.faces[faceOf[other]];
			join(roots, corner, otherNext);
			join(roots, next, other);
		}
	}
	let sums: Vec<float64> = new Array(cornerCount * 3);
	let areas: Vec<Real3> = [];
	for (let face = 0; face < mesh.faceCount(); face++) {
		const area = areaOf(mesh, face);
		areas.push(area);
		for (let corner = mesh.faces[face]; corner < mesh.faces[face + 1]; corner++) {
			const at = rootOf(roots, corner) * 3;
			sums[at] += area.x;
			sums[at + 1] += area.y;
			sums[at + 2] += area.z;
		}
	}
	let normals: Vec<float32> = [];
	for (let corner = 0; corner < cornerCount; corner++) {
		const at = rootOf(roots, corner) * 3;
		pushUnit(normals, real3(sums[at], sums[at + 1], sums[at + 2]), areas[faceOf[corner]]);
	}
	return normals;
}

// `v` at unit length; `instead`, else up, for one that has none.
export function pushUnit(ref normals: Vec<float32>, v: Real3, instead: Real3): void {
	let length = lengthOf(v);
	let from = v;
	if (!(length > 0.0) || !Number.isFinite(length)) {
		from = instead;
		length = lengthOf(instead);
	}
	if (!(length > 0.0) || !Number.isFinite(length)) {
		from = real3(0.0, 1.0, 0.0);
		length = 1.0;
	}
	normals.push((from.x / length) as float32);
	normals.push((from.y / length) as float32);
	normals.push((from.z / length) as float32);
}

// Rows of words, each kept once.
class VertexRows {
	words: Vec<uint32> = [];
	private width: int32;
	private slots: Vec<int32>;
	private taken: int32 = 0;

	constructor(width: int32) {
		this.width = width;
		this.slots = new Array(1024);
	}

	count(): int32 { return this.taken; }

	// Where the row that `row` equals is, appended when it is new.
	indexOf(row: Readonly<Span<uint32>>): int32 {
		if (this.taken * 2 >= (this.slots.length as int32)) { this.grow(); }
		const at = this.slotOf(row);
		if (this.slots[at] > 0) { return this.slots[at] - 1; }
		for (const word of row) { this.words.push(word); }
		this.taken++;
		this.slots[at] = this.taken;
		return this.taken - 1;
	}

	private slotOf(row: Readonly<Span<uint32>>): int32 {
		let hash: uint32 = 2166136261;
		for (const word of row) {
			hash = (hash ^ word) * 16777619;
			hash ^= hash >> 15;
		}
		const mask = (this.slots.length as uint32) - 1;
		let at = (hash & mask) as int32;
		while (this.slots[at] > 0 && !this.holds(this.slots[at] - 1, row)) { at = (((at as uint32) + 1) & mask) as int32; }
		return at;
	}

	private holds(index: int32, row: Readonly<Span<uint32>>): boolean {
		for (let i = 0; i < this.width; i++) {
			if (this.words[index * this.width + i] != row[i]) { return false; }
		}
		return true;
	}

	private grow(): void {
		this.slots = new Array((this.slots.length as int32) * 2);
		for (let index = 0; index < this.taken; index++) {
			const from = index * this.width;
			const row: Vec<uint32> = [...this.words[from..from + this.width]];
			this.slots[this.slotOf(row)] = index + 1;
		}
	}
}

class Corners {
	private values: Vec<float32> = [];
	private width: int32;

	constructor(width: int32) { this.width = width; }

	put(value: float32): void { this.values.push(value); }

	write(document: ModelDocument, shape: string): int32 { return document.floats(this.values, shape, this.width); }
}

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
