// The polygons, layers, skins and shapes of an FBX geometry (three.js
// examples/jsm/loaders/FBXLoader.js:1880-2700 @61de141; an index past its layer, smoothing groups
// and edges as ufbx.c ufbxi_read_mesh and ufbxi_read_vertex_element of Godot @e7cfa294).

import { srgbToLinear } from "../math/math3d";
import { childOf, FbxNode } from "./fbxNodes";
import { FbxObject, FbxScene, realsIn, textOfChild, wholeOfChild, wholesIn } from "./fbxScene";
import { ModelDocument } from "./modelDocument";
import {
	faceCount,
	ModelMesh,
	modelMesh,
	ModelShape,
	ModelUvs,
	pushUnit,
	smoothedNormals,
	Smoothing,
} from "./modelMesh";
import { Affine, real3, ZERO3 } from "./modelMath";

export interface FbxGeometry {
	name: string;
	mesh: ModelMesh;
	// Per face, which of the model's materials it takes.
	materials: Vec<int32>;
}

// What a layer holds for a corner, by the way it is mapped; -1 for nothing.
struct LayerMap {
	of: Vec<int32>;
	known: boolean;
}

const NOWHERE: int32 = -1;

function whole32(value: int64): int32 {
	return value < -2147483648 || value > 2147483647 ? NOWHERE : value as int32;
}

function readPolygons(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	mesh: ModelMesh,
): Result<void, string> {
	for (const value of try realsIn(bytes, node, "Vertices")) {
		mesh.points.push(value as float32);
	}
	if (mesh.points.length % 3 != 0) {
		return Result.err("its vertices are not three numbers each");
	}
	const pointCount = (mesh.points.length as int32) / 3;
	for (const written of try wholesIn(bytes, node, "PolygonVertexIndex")) {
		// The last corner of a polygon is written as its complement.
		const point = written < 0 ? -(written + 1) : written;
		if (point >= pointCount) {
			return Result.err(`a polygon names vertex ${point} of ${pointCount}`);
		}
		mesh.corners.push(point as int32);
		if (written < 0) { mesh.faces.push(mesh.corners.length as int32); }
	}
	if (mesh.faces[mesh.faces.length - 1] != (mesh.corners.length as int32)) {
		mesh.faces.push(mesh.corners.length as int32);
	}
	return Result.ok(null);
}

function layerMap(
	bytes: Readonly<Span<uint8>>, mesh: ModelMesh, layer: FbxNode, indexName: string, held: int32,
): Result<LayerMap, string> {
	const cornerCount = mesh.corners.length as int32;
	const indexed =
		childOf(layer, indexName) !== null &&
		textOfChild(layer, "ReferenceInformationType") != "Direct";
	let indices: Vec<int64> = [];
	if (indexed) { indices = try wholesIn(bytes, layer, indexName); }
	const written = indexed ? indices.length as int32 : held;
	let mapping = textOfChild(layer, "MappingInformationType");
	// Old exporters say ByPolygon for ByPolygonVertex (ufbx.c:12783).
	if (mapping == "ByPolygon" && written == cornerCount) { mapping = "ByPolygonVertex"; }
	let map: LayerMap = { of: [], known: true };
	for (let face = 0; face < mesh.faceCount(); face++) {
		for (let corner = mesh.faces[face]; corner < mesh.faces[face + 1]; corner++) {
			let at: int32 = NOWHERE;
			if (mapping == "ByPolygonVertex") { at = corner; }
			else if (mapping == "ByPolygon") { at = face; }
			else if (mapping == "ByVertice" || mapping == "ByVertex") { at = mesh.corners[corner]; }
			else if (mapping == "AllSame") { at = 0; }
			else { map.known = false; }
			if (indexed) { at = at >= 0 && at < written ? whole32(indices[at]) : NOWHERE; }
			map.of.push(at < held ? Math.max(at, NOWHERE) : NOWHERE);
		}
	}
	return Result.ok(move map);
}

function readNormals(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	mesh: ModelMesh,
	document: ModelDocument,
): Result<void, string> {
	const layer = childOf(node, "LayerElementNormal");
	let values: Vec<float64> = [];
	let of: Vec<int32> = [];
	if (layer !== null) {
		values = try realsIn(bytes, layer, "Normals");
		const map = try layerMap(bytes, mesh, layer, "NormalsIndex", (values.length as int32) / 3);
		if (!map.known) {
			document.leaveOut(`normals mapped ${textOfChild(layer, "MappingInformationType")}`);
		}
		of = map.of;
	}
	const missing = of.length == 0 || of.includes(NOWHERE);
	const made: Vec<float32> = missing
		? smoothedNormals(mesh, try readSmoothing(bytes, node, mesh))
		: [];
	for (let corner = 0; corner < (mesh.corners.length as int32); corner++) {
		const at = of.length == 0 ? NOWHERE : of[corner] * 3;
		if (at < 0) {
			for (let axis = 0; axis < 3; axis++) { mesh.normals.push(made[corner * 3 + axis]); }
		} else {
			pushUnit(mesh.normals, real3(values[at], values[at + 1], values[at + 2]), ZERO3);
		}
	}
	return Result.ok(null);
}

function readSmoothing(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	mesh: ModelMesh,
): Result<Smoothing, string> {
	let smoothing: Smoothing = { groups: [], masks: true, edges: [] };
	const layer = childOf(node, "LayerElementSmoothing");
	if (layer === null) { return Result.ok(move smoothing); }
	const values = try wholesIn(bytes, layer, "Smoothing");
	const mapping = textOfChild(layer, "MappingInformationType");
	if (mapping == "ByPolygon" && values.length >= mesh.faceCount()) {
		for (let face = 0; face < mesh.faceCount(); face++) {
			smoothing.groups.push((values[face] & 2147483647) as int32);
		}
	} else if (mapping == "ByEdge") {
		const edges = try wholesIn(bytes, node, "Edges");
		smoothing.edges = new Array(mesh.corners.length as int32);
		for (let edge = 0; edge < Math.min(edges.length, values.length); edge++) {
			const corner = edges[edge];
			if (values[edge] != 0 && corner >= 0 && corner < mesh.corners.length) {
				smoothing.edges[corner as int32] = 1;
			}
		}
	}
	return Result.ok(move smoothing);
}

function readUvs(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	mesh: ModelMesh,
	document: ModelDocument,
): Result<void, string> {
	for (const layer of node.children) {
		if (layer.name != "LayerElementUV") { continue; }
		const values = try realsIn(bytes, layer, "UV");
		const map = try layerMap(bytes, mesh, layer, "UVIndex", (values.length as int32) / 2);
		if (!map.known) {
			document.leaveOut(
				`texture coordinates mapped ${textOfChild(layer, "MappingInformationType")}`,
			);
			continue;
		}
		const set: ModelUvs = { name: textOfChild(layer, "Name"), uvs: [] };
		for (const at of map.of) {
			set.uvs.push(at < 0 ? 0.0 : values[at * 2] as float32);
			set.uvs.push(at < 0 ? 0.0 : values[at * 2 + 1] as float32);
		}
		mesh.uvSets.push(set);
	}
	return Result.ok(null);
}

function readColours(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	mesh: ModelMesh,
	document: ModelDocument,
): Result<void, string> {
	const layer = childOf(node, "LayerElementColor");
	if (layer === null) { return Result.ok(null); }
	const values = try realsIn(bytes, layer, "Colors");
	const map = try layerMap(bytes, mesh, layer, "ColorIndex", (values.length as int32) / 4);
	if (values.length == 0) { return Result.ok(null); }
	if (!map.known) {
		document.leaveOut(`vertex colours mapped ${textOfChild(layer, "MappingInformationType")}`);
		return Result.ok(null);
	}
	for (const at of map.of) {
		for (let part = 0; part < 3; part++) {
			mesh.colours.push(at < 0 ? 1.0 : srgbToLinear(values[at * 4 + part] as float32));
		}
		mesh.colours.push(at < 0 ? 1.0 : values[at * 4 + 3] as float32);
	}
	return Result.ok(null);
}

function readMaterials(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	mesh: ModelMesh,
): Result<Vec<int32>, string> {
	let slots: Vec<int32> = [];
	const layer = childOf(node, "LayerElementMaterial");
	let values: Vec<int64> = [];
	if (layer !== null) { values = try wholesIn(bytes, layer, "Materials"); }
	const perFace = layer !== null && textOfChild(layer, "MappingInformationType") == "ByPolygon";
	for (let face = 0; face < mesh.faceCount(); face++) {
		const at = perFace ? face : 0;
		slots.push(at < (values.length as int32) ? Math.max(whole32(values[at]), 0) : 0);
	}
	return Result.ok(move slots);
}

export function geometryOf(
	bytes: Readonly<Span<uint8>>,
	object: FbxObject,
	document: ModelDocument,
): Result<FbxGeometry, string> {
	const node = object.node;
	const mesh = modelMesh();
	const _polygons = try readPolygons(bytes, node, mesh);
	const _normals = try readNormals(bytes, node, mesh, document);
	const _uvs = try readUvs(bytes, node, mesh, document);
	const _colours = try readColours(bytes, node, mesh, document);
	const materials = try readMaterials(bytes, node, mesh);
	if (childOf(node, "LayerElementHole") !== null) {
		document.leaveOut("polygons marked as holes, which are drawn");
	}
	if (wholeOfChild(node, "Smoothness", 0) > 0) {
		document.leaveOut("subdivision, so its cage is drawn");
	}
	return Result.ok({ name: object.name, mesh: mesh, materials: materials });
}

// An offset per point for the points the shape moves.
export function shapeOf(
	bytes: Readonly<Span<uint8>>,
	object: FbxObject,
	pointCount: int32,
): Result<ModelShape, string> {
	const shape: ModelShape = { points: new Array(pointCount * 3), normals: [] };
	const moved = try wholesIn(bytes, object.node, "Indexes");
	const offsets = try realsIn(bytes, object.node, "Vertices");
	const turns = try realsIn(bytes, object.node, "Normals");
	if (offsets.length < moved.length * 3) {
		return Result.err(`shape "${object.name}" moves more vertices than it holds`);
	}
	const turning = turns.length > 0 && turns.length >= moved.length * 3;
	if (turning) { shape.normals = new Array(pointCount * 3); }
	for (let i = 0; i < (moved.length as int32); i++) {
		const point = moved[i];
		if (point < 0 || point >= pointCount) {
			return Result.err(`shape "${object.name}" moves vertex ${point} of ${pointCount}`);
		}
		for (let axis = 0; axis < 3; axis++) {
			const at = (point as int32) * 3 + axis;
			shape.points[at] = offsets[i * 3 + axis] as float32;
			if (turning) { shape.normals[at] = turns[i * 3 + axis] as float32; }
		}
	}
	return Result.ok(shape);
}

export interface FbxCluster {
	bone: int32;
	// When they were bound: from the mesh's model to the bone, and from the bone to the scene. null
	// when the file leaves it out.
	fromBone: Affine | null;
	boundAt: Affine | null;
}

// Four columns of four, the last row 0 0 0 1.
export function affineIn(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	name: string,
): Result<Affine | null, string> {
	const m = try realsIn(bytes, node, name);
	if (m.length < 16) { return Result.ok(null); }
	for (const value of m) {
		if (!Number.isFinite(value)) { return Result.ok(null); }
	}
	return Result.ok({
		x: real3(m[0], m[1], m[2]), y: real3(m[4], m[5], m[6]), z: real3(m[8], m[9], m[10]),
		origin: real3(m[12], m[13], m[14]),
	});
}

const MOST_JOINTS: int32 = 65535;

// Fills the mesh's joints, as indices into the clusters it answers, and weights, the four largest
// of a point. A point no cluster weighs takes the joint after the last cluster, which whoever
// builds the skin gives the mesh's own node.
export function skinOf(
	bytes: Readonly<Span<uint8>>,
	scene: FbxScene,
	object: FbxObject,
	mesh: ModelMesh,
	document: ModelDocument,
): Result<FbxCluster[], string> {
	const clusters: FbxCluster[] = [];
	const pointCount = (mesh.points.length as int32) / 3;
	for (const link of object.sources) {
		const skin = scene.objects[link.object];
		if (skin.kind != "Deformer" || skin.subtype != "Skin") { continue; }
		const how = textOfChild(skin.node, "SkinningType");
		if (how == "DualQuaternion" || how == "Blend") {
			document.leaveOut("dual quaternion skinning, drawn as linear");
		}
		for (const part of skin.sources) {
			const cluster = scene.objects[part.object];
			if (cluster.kind != "Deformer" || cluster.subtype != "Cluster") { continue; }
			const bone = boneOf(scene, cluster);
			if (bone < 0) { continue; }
			if (clusters.length >= MOST_JOINTS) {
				return Result.err(`a skin has more than ${MOST_JOINTS} joints`);
			}
			if (mesh.joints.length == 0) {
				mesh.joints = new Array(pointCount * 4);
				mesh.weights = new Array(pointCount * 4);
			}
			const _weights = try addWeights(
				bytes,
				cluster,
				clusters.length as int32,
				mesh,
				document,
			);
			clusters.push({
				bone: bone,
				fromBone: try affineIn(bytes, cluster.node, "Transform"),
				boundAt: try affineIn(bytes, cluster.node, "TransformLink"),
			});
		}
	}
	if (clusters.length == 0) { return Result.ok(clusters); }
	for (let point = 0; point < pointCount; point++) {
		if (mesh.weights[point * 4] > 0.0) { continue; }
		mesh.joints[point * 4] = clusters.length as int32;
		mesh.weights[point * 4] = 1.0;
	}
	return Result.ok(clusters);
}

function boneOf(scene: FbxScene, cluster: FbxObject): int32 {
	for (const link of cluster.sources) {
		if (scene.objects[link.object].kind == "Model") { return link.object; }
	}
	return NOWHERE;
}

function addWeights(
	bytes: Readonly<Span<uint8>>,
	cluster: FbxObject,
	joint: int32,
	mesh: ModelMesh,
	document: ModelDocument,
): Result<void, string> {
	const points = try wholesIn(bytes, cluster.node, "Indexes");
	const weights = try realsIn(bytes, cluster.node, "Weights");
	const pointCount = (mesh.points.length as int32) / 3;
	if (points.length != weights.length) {
		return Result.err(`cluster "${cluster.name}" holds ${points.length} vertices and ` +
			`${weights.length} weights`);
	}
	for (let i = 0; i < (points.length as int32); i++) {
		if (points[i] < 0 || points[i] >= pointCount) {
			return Result.err(
				`cluster "${cluster.name}" weighs vertex ${points[i]} of ${pointCount}`,
			);
		}
		if (weights[i] > 0.0 && Number.isFinite(weights[i])) {
			weigh(mesh, points[i] as int32, joint, weights[i] as float32, document);
		}
	}
	return Result.ok(null);
}

// Keeps a point's four largest weights, the largest first.
function weigh(
	mesh: ModelMesh,
	point: int32,
	joint: int32,
	weight: float32,
	document: ModelDocument,
): void {
	const from = point * 4;
	for (let i = from; i < from + 4; i++) {
		if (mesh.weights[i] > 0.0 && mesh.joints[i] == joint) { return; }
	}
	if (mesh.weights[from + 3] > 0.0) {
		document.leaveOut("the weights of a vertex past its four largest");
	}
	if (weight <= mesh.weights[from + 3]) { return; }
	let at = from + 3;
	while (at > from && mesh.weights[at - 1] < weight) {
		mesh.weights[at] = mesh.weights[at - 1];
		mesh.joints[at] = mesh.joints[at - 1];
		at--;
	}
	mesh.weights[at] = weight;
	mesh.joints[at] = joint;
}
