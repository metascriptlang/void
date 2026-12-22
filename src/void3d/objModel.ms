// Wavefront OBJ, polygons only (three.js examples/jsm/loaders/OBJLoader.js @61de141), into the glTF
// document gltf.ms reads. Two differences: an index that points nowhere is refused where three.js
// draws NaN, and faces of one smoothing group share their normals when the file has none (Godot
// editor/import/3d/resource_importer_obj.cpp @e7cfa294), where three.js leaves them flat.

import { Wrap } from "../gpu/state";
import { GltfFile, GltfImages, GltfMaterialImport } from "./gltf";
import { linearColour, MtlMap, MtlMaterial, readMtl } from "./objMaterials";
import { ModelDocument, ModelMaterial, ModelRead, modelNode, PLAIN_MATERIAL } from "./modelDocument";
import { faceCount, ModelMesh, ModelUvs, modelMesh, primitiveOf, PrimitiveLook, pushUnit, smoothedNormals, UV_AS_WRITTEN } from "./modelMesh";
import { real3, ZERO3 } from "./modelMath";
import { lineEnds, lineOf, realAt, restOfLine, skipBlanks, skipLine, wholeAt, wordAt, writtenPath } from "./modelText";
import { JsonValue } from "std/serialize/json/types";

const NO_MATERIAL: int32 = -1;

interface ObjObject {
	name: string;
	faces: Vec<int32>;
}

interface ObjScene {
	mesh: ModelMesh;
	uvs: Vec<float32>;
	normals: Vec<float32>;
	// Linear rgb per point, white where the file gives none; empty when it gives none at all.
	colours: Vec<float32>;
	// Of each corner, -1 for none.
	uvOf: Vec<int32>;
	normalOf: Vec<int32>;
	groups: Vec<int32>;
	materials: string[];
	materialOf: Map<string, int32>;
	faceMaterials: Vec<int32>;
	material: int32;
	group: int32;
	objects: ObjObject[];
}

// The names a `mtllib` line gives; "a b.mtl c.mtl" is "a b.mtl" and "c.mtl".
function libraryNames(line: string): string[] {
	const names: string[] = [];
	let from: int32 = 0;
	while (from < (line.length as int32)) {
		const end = line.toLowerCase().indexOf(".mtl ", from) as int32;
		const to = end < 0 ? line.length as int32 : end + 4;
		const name = writtenPath(line.substring(from, to));
		if (name.length > 0) { names.push(name); }
		from = to + 1;
	}
	return names;
}

// The material libraries the file names, beside it.
export function objLibraries(bytes: Readonly<Span<uint8>>): string[] {
	const names: string[] = [];
	let at: int32 = 0;
	while (at < (bytes.length as int32)) {
		skipBlanks(bytes, at);
		if (at < (bytes.length as int32) && bytes[at] == "m".code && wordAt(bytes, at) == "mtllib") {
			for (const name of libraryNames(restOfLine(bytes, at))) {
				if (!names.includes(name)) { names.push(name); }
			}
		}
		skipLine(bytes, at);
	}
	return names;
}

function readReals(bytes: Readonly<Span<uint8>>, ref at: int32, ref into: Vec<float32>, most: int32): int32 {
	let count: int32 = 0;
	while (count < most) {
		skipBlanks(bytes, at);
		const before = at;
		const value = realAt(bytes, at);
		if (at == before) { break; }
		into.push(value as float32);
		count++;
	}
	return count;
}

function readPoint(bytes: Readonly<Span<uint8>>, ref at: int32, scene: ObjScene): Result<void, string> {
	let parts: Vec<float32> = [];
	const count = readReals(bytes, at, parts, 7);
	if (count < 3) { return Result.err("a vertex has fewer than three coordinates"); }
	for (let i = 0; i < 3; i++) { scene.mesh.points.push(parts[i]); }
	if (count < 6) {
		if (scene.colours.length > 0) { for (let i = 0; i < 3; i++) { scene.colours.push(1.0); } }
		return Result.ok(null);
	}
	const points = (scene.mesh.points.length as int32) / 3;
	while ((scene.colours.length as int32) < (points - 1) * 3) { scene.colours.push(1.0); }
	const colour = linearColour(parts[count - 3] as float64, parts[count - 2] as float64, parts[count - 1] as float64);
	scene.colours.push(colour.x as float32);
	scene.colours.push(colour.y as float32);
	scene.colours.push(colour.z as float32);
	return Result.ok(null);
}

// Counted from 1, or back from the last with a minus.
function resolved(written: int64, count: int32, what: string): Result<int32, string> {
	const index = written > 0 ? written - 1 : (count as int64) + written;
	if (written == 0 || index < 0 || index >= count) { return Result.err(`a face names ${what} ${written} of ${count}`); }
	return Result.ok(index as int32);
}

// v, v/vt, v//vn or v/vt/vn.
function readCorner(bytes: Readonly<Span<uint8>>, ref at: int32, scene: ObjScene): Result<void, string> {
	const slash = "/".code as uint8;
	const point = try resolved(wholeAt(bytes, at), (scene.mesh.points.length as int32) / 3, "vertex");
	let uv: int32 = -1;
	let normal: int32 = -1;
	if (at < (bytes.length as int32) && bytes[at] == slash) {
		at++;
		let before = at;
		const uvWritten = wholeAt(bytes, at);
		if (at > before) { uv = try resolved(uvWritten, (scene.uvs.length as int32) / 2, "texture coordinate"); }
		if (at < (bytes.length as int32) && bytes[at] == slash) {
			at++;
			before = at;
			const normalWritten = wholeAt(bytes, at);
			if (at > before) { normal = try resolved(normalWritten, (scene.normals.length as int32) / 3, "normal"); }
		}
	}
	scene.mesh.corners.push(point);
	scene.uvOf.push(uv);
	scene.normalOf.push(normal);
	return Result.ok(null);
}

function readFace(bytes: Readonly<Span<uint8>>, ref at: int32, scene: ObjScene, document: ModelDocument): Result<void, string> {
	const mesh = scene.mesh;
	const from = mesh.corners.length as int32;
	if (scene.material == NO_MATERIAL) { useMaterial(scene, ""); }
	while (true) {
		skipBlanks(bytes, at);
		if (lineEnds(bytes, at) || bytes[at] == "#".code) { break; }
		const before = at;
		const _corner = try readCorner(bytes, at, scene);
		if (at == before) { return Result.err("a face holds a word that is no index"); }
	}
	if ((mesh.corners.length as int32) - from < 3) {
		while ((mesh.corners.length as int32) > from) {
			mesh.corners.pop();
			scene.uvOf.pop();
			scene.normalOf.pop();
		}
		document.leaveOut("faces of fewer than three corners");
		return Result.ok(null);
	}
	mesh.faces.push(mesh.corners.length as int32);
	scene.groups.push(scene.group);
	scene.faceMaterials.push(scene.material);
	scene.objects[scene.objects.length - 1].faces.push(mesh.faceCount() - 1);
	return Result.ok(null);
}

// `o` and `g` alike start an object, and one still empty takes the new name (OBJLoader.js:55-75).
function startObject(scene: ObjScene, name: string): void {
	const last = scene.objects[scene.objects.length - 1];
	if (last.faces.length == 0) { last.name = name; return; }
	scene.objects.push({ name: name, faces: [] });
}

function useMaterial(scene: ObjScene, name: string): void {
	const known = scene.materialOf.get(name);
	if (known !== null) { scene.material = known; return; }
	scene.material = scene.materials.length as int32;
	scene.materials.push(name);
	scene.materialOf.set(name, scene.material);
}

// Statements that draw nothing, or belong to a curve or a surface that is named already.
function saysNothing(key: string): boolean {
	return match (key) {
		"" | "mtllib" | "vp" | "mg" | "lod" | "bevel" | "c_interp" | "d_interp" | "maplib" | "shadow_obj" | "trace_obj"
			| "end" | "parm" | "trim" | "hole" | "scrv" | "sp" | "con" | "deg" | "bmat" | "step" => true,
		_ => key.startsWith("#"),
	};
}

function readLine(bytes: Readonly<Span<uint8>>, ref at: int32, scene: ObjScene, document: ModelDocument): Result<void, string> {
	const key = wordAt(bytes, at);
	if (key == "v") { return readPoint(bytes, at, scene); }
	if (key == "f") { return readFace(bytes, at, scene, document); }
	if (key == "vn") {
		if (readReals(bytes, at, scene.normals, 3) < 3) { return Result.err("a normal has fewer than three parts"); }
	} else if (key == "vt") {
		const parts = readReals(bytes, at, scene.uvs, 2);
		if (parts < 1) { return Result.err("a texture coordinate is empty"); }
		if (parts < 2) { scene.uvs.push(0.0); }
	} else if (key == "o" || key == "g") {
		startObject(scene, restOfLine(bytes, at));
	} else if (key == "usemtl") {
		useMaterial(scene, restOfLine(bytes, at));
	} else if (key == "s") {
		const group = restOfLine(bytes, at);
		let after: int32 = 0;
		const number = wholeAt(group.asBytes(), after);
		// ZBrush writes a bare "s" for smooth.
		scene.group = group == "" || group == "on" ? 1 : (number > 0 && number < 2147483647 ? number as int32 : 0);
	} else if (key == "l") {
		document.leaveOut("lines (l)");
	} else if (key == "p") {
		document.leaveOut("points (p)");
	} else if (key == "cstype" || key == "curv" || key == "curv2" || key == "surf") {
		document.leaveOut(`curves and surfaces (${key})`);
	} else if (!saysNothing(key)) {
		document.leaveOut(`"${key}" statements`);
	}
	return Result.ok(null);
}

function readScene(bytes: Readonly<Span<uint8>>, document: ModelDocument): Result<ObjScene, string> {
	const scene: ObjScene = {
		mesh: modelMesh(), uvs: [], normals: [], colours: [], uvOf: [], normalOf: [], groups: [], materials: [],
		materialOf: new Map<string, int32>(), faceMaterials: [], material: NO_MATERIAL, group: 0,
		objects: [{ name: "", faces: [] }],
	};
	let at: int32 = 0;
	if (bytes.length >= 3 && bytes[0] == 239 && bytes[1] == 187 && bytes[2] == 191) { at = 3; }
	while (at < (bytes.length as int32)) {
		const from = at;
		const read = readLine(bytes, at, scene, document);
		if (!read.ok) { return Result.err(`line ${lineOf(bytes, from)}: ${read.error}`); }
		skipLine(bytes, at);
	}
	return Result.ok(scene);
}

function fillCorners(scene: ObjScene): void {
	const mesh = scene.mesh;
	const smoothed = scene.normalOf.includes(-1)
		? smoothedNormals(mesh, { groups: scene.groups, masks: false, edges: [] }) : [];
	const coloured = scene.colours.length > 0;
	const uvs: ModelUvs = { name: "", uvs: [] };
	if (scene.uvs.length > 0) { mesh.uvSets.push(uvs); }
	for (let corner = 0; corner < (mesh.corners.length as int32); corner++) {
		const normal = scene.normalOf[corner] * 3;
		if (normal >= 0) {
			pushUnit(mesh.normals, real3(
				scene.normals[normal] as float64, scene.normals[normal + 1] as float64, scene.normals[normal + 2] as float64,
			), ZERO3);
		} else {
			for (let axis = 0; axis < 3; axis++) { mesh.normals.push(smoothed[corner * 3 + axis]); }
		}
		if (scene.uvs.length > 0) {
			const uv = scene.uvOf[corner] * 2;
			uvs.uvs.push(uv < 0 ? 0.0 : scene.uvs[uv]);
			uvs.uvs.push(uv < 0 ? 0.0 : scene.uvs[uv + 1]);
		}
		if (coloured) {
			for (let part = 0; part < 3; part++) { mesh.colours.push(scene.colours[mesh.corners[corner] * 3 + part]); }
			mesh.colours.push(1.0);
		}
	}
}

function placedAlike(a: MtlMap, b: MtlMap): boolean { return a.place == b.place && a.clamp == b.clamp; }

// The material's textures share its first one's place, the colour's when it has one.
function lookOf(document: ModelDocument, from: MtlMaterial): PrimitiveLook {
	let look: ModelMaterial = from.look;
	const first = from.map ?? from.emissiveMap ?? from.normalMap;
	const wrap = first !== null && first.clamp ? Wrap.Clamp : Wrap.Repeat;
	for (const what of from.leftOut) { document.leaveOut(`${look.name}: ${what}`); }
	if (first !== null) {
		for (const map of [from.map, from.emissiveMap, from.normalMap]) {
			if (map !== null && !placedAlike(map, first)) { document.leaveOut(`${look.name}: the placement of ${map.path}`); }
		}
	}
	const colour = from.map;
	if (colour !== null) { look.texture = document.texture(colour.path, wrap); }
	const emissive = from.emissiveMap;
	if (emissive !== null) {
		look.emissiveTexture = document.texture(emissive.path, wrap);
		if (!from.emits) { look.emissive = real3(1.0, 1.0, 1.0); }
	}
	const normal = from.normalMap;
	if (normal !== null) { look.normalTexture = document.texture(normal.path, wrap); }
	const alpha = from.alphaMap;
	if (alpha !== null) {
		if (colour !== null && alpha.path == colour.path) { look.blend = true; }
		else { document.leaveOut(`${look.name}: map_d ${alpha.path}`); }
	}
	return {
		material: document.material(look), place: first === null ? UV_AS_WRITTEN : first.place, secondPlace: UV_AS_WRITTEN,
		textured: first !== null, uvSet: 0, secondUvSet: -1, tangents: false, mirrored: false,
	};
}

function materialLooks(document: ModelDocument, scene: ObjScene, libraries: Map<string, MtlMaterial>): PrimitiveLook[] {
	const looks: PrimitiveLook[] = [];
	for (const name of scene.materials) {
		const known = libraries.get(name);
		if (known !== null) { looks.push(lookOf(document, known)); continue; }
		if (name != "") { document.leaveOut(`material "${name}": no library of the model holds it`); }
		looks.push(plainLook(document, name));
	}
	return looks;
}

function plainLook(document: ModelDocument, name: string): PrimitiveLook {
	let look = PLAIN_MATERIAL;
	look.name = name;
	return {
		material: document.material(look), place: UV_AS_WRITTEN, secondPlace: UV_AS_WRITTEN, textured: false,
		uvSet: 0, secondUvSet: -1, tangents: false, mirrored: false,
	};
}

function addObject(document: ModelDocument, scene: ObjScene, looks: Readonly<Span<PrimitiveLook>>, object: ObjObject): void {
	const order: int32[] = [];
	const facesOf = new Map<int32, int32[]>();
	for (const face of object.faces) {
		const material = scene.faceMaterials[face];
		const known = facesOf.get(material);
		if (known !== null) { known.push(face); continue; }
		facesOf.set(material, [face]);
		order.push(material);
	}
	const primitives: JsonValue[] = [];
	for (const material of order) {
		const primitive = primitiveOf(document, scene.mesh, facesOf.get(material) ?? [], looks[material]);
		if (primitive !== null) { primitives.push(primitive); }
	}
	if (primitives.length == 0) { return; }
	const node = modelNode(object.name);
	node.mesh = document.mesh(object.name, primitives);
	document.roots.push(document.node(node));
}

// `files` holds the libraries that arrived, named as objLibraries names them.
export function readObj(
	bytes: Readonly<Span<uint8>>, source: string, materials: GltfMaterialImport, images: GltfImages, files: Readonly<Span<GltfFile>>,
): Result<ModelRead, string> {
	const document = new ModelDocument(materials);
	const read = readScene(bytes, document);
	if (!read.ok) { return Result.err(`${source}: ${read.error}`); }
	const scene = read.value;
	if (scene.mesh.faceCount() == 0) { return Result.err(`${source}: it holds no face, so it is no OBJ or one of lines and points`); }
	const libraries = new Map<string, MtlMaterial>();
	for (const file of files) { readMtl(file.bytes, file.name, libraries); }
	fillCorners(scene);
	const looks = materialLooks(document, scene, libraries);
	for (const object of scene.objects) { addObject(document, scene, looks, object); }
	return document.read(source, materials, images);
}
