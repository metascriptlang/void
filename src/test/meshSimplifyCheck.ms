import { Vec3, vec3 } from "../math/math3d";
import { DrawItem } from "../void3d/draw";
import { generateLevels } from "../void3d/generatedLevels";
import { GltfData, addMesh, identityTransform } from "../void3d/gltf/data";
import { GltfMeshBinding, addGltfBoundNodes } from "../void3d/gltfScene";
import {
	MeshData, MeshError, Rgba, addGeoSphere, addGrid, addSphere, addTorus, addTriangle, addVertex,
	indexAt, indexCount, stride, triangleCount, validIndices, vertexCount,
} from "../void3d/meshData";
import { rangeFor, screenRatioFor } from "../void3d/meshLod";
import { simplified } from "../void3d/meshSimplify";
import { simplifiedIndices } from "../void3d/meshopt/simplify";
import { Scene3D, refresh, rootId } from "../void3d/scene";
import { contextOf, materialAt, meshAt } from "./drawHelpers";

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

function ball(radius: float32, subdivisions: int32): MeshData {
	let data: MeshData = MeshData.empty();
	if (!addGeoSphere(data, radius, WHITE, subdivisions).ok) { unreachable; }
	return data;
}

function sheet(): MeshData {
	let data: MeshData = MeshData.empty();
	if (!addGrid(data, 10, 10, 1.0, 1.0, WHITE).ok) { unreachable; }
	return data;
}

function placeOf(data: Readonly<MeshData>, vertex: int32): Vec3 {
	const at: int32 = vertex * data.stride();
	return vec3(data.vertices[at], data.vertices[at + 1], data.vertices[at + 2]);
}

function made(data: Readonly<MeshData>, keep: float32, maxError: float32): MeshData {
	const result = data.simplified({ keep, maxError });
	if (!result.ok || !result.value.validIndices()) { unreachable; }
	return result.value;
}

// Edges with no triangle on their other side.
function openEdges(data: Readonly<MeshData>): int32 {
	let edges: Map<string, int32> = new Map();
	const nameOf = (index: int32): string => {
		const p: Vec3 = placeOf(data, data.indexAt(index) as int32);
		return `${p.x + 0.0} ${p.y + 0.0} ${p.z + 0.0}`;
	};
	for (let i = 0; i < data.indexCount(); i++) {
		const a: string = nameOf(i);
		const b: string = nameOf(i % 3 == 2 ? i - 2 : i + 1);
		const back: string = `${b}|${a}`;
		const waiting: int32 = edges.get(back) ?? 0;
		if (waiting > 0) { edges.set(back, waiting - 1); continue; }
		const forth: string = `${a}|${b}`;
		edges.set(forth, (edges.get(forth) ?? 0) + 1);
	}
	let open: int32 = 0;
	for (const count of edges.values()) { open += count; }
	return open;
}

// The indices left of `data` with its heights waved, by the original's own runs of the same input.
function leftOf(data: Readonly<MeshData>, target: int32, maxError: float32): int32 {
	let positions: Vec<Vec3> = [];
	let indices: Vec<int32> = [];
	for (let v = 0; v < data.vertexCount(); v++) {
		let p: Vec3 = placeOf(data, v);
		p.y += (Math.sin((p.x * 1.7) as float64) * Math.cos((p.z * 2.3) as float64) * 0.4) as float32;
		positions.push(p);
	}
	for (let i = 0; i < data.indexCount(); i++) { indices.push(data.indexAt(i) as int32); }
	return simplifiedIndices(indices, positions, target, maxError).length as int32;
}

test "a ball keeps a quarter of its triangles, stays closed and stays round" {
	const full: MeshData = ball(2.0, 4);
	const less: MeshData = made(full, 0.25, 0.05);
	assert less.triangleCount() == full.triangleCount() / 4;
	assert less.vertexCount() < full.vertexCount() / 3 && openEdges(less) == 0;
	for (let i = 0; i < less.indexCount(); i += 3) {
		const a: Vec3 = placeOf(less, less.indexAt(i) as int32);
		const b: Vec3 = placeOf(less, less.indexAt(i + 1) as int32);
		const c: Vec3 = placeOf(less, less.indexAt(i + 2) as int32);
		assert (a + b + c).scaled(1.0 / 3.0).length() > 1.9;
	}
}

test "the error stops it before the share does" {
	const full: MeshData = ball(2.0, 4);
	const strict: MeshData = made(full, 0.0, 0.005);
	const loose: MeshData = made(full, 0.0, 0.05);
	assert strict.triangleCount() > loose.triangleCount() && loose.triangleCount() > 0;
	assert made(full, 1.0, 1.0).triangleCount() == full.triangleCount();
}

test "as many indices are left as the original leaves" {
	assert leftOf(ball(1.0, 3), 75, 0.01) == 1308;
	assert leftOf(ball(1.0, 3), 384, 0.5) == 384;
	let ring: MeshData = MeshData.empty();
	assert addTorus(ring, 1.0, 0.3, WHITE, 48, 24).ok;
	assert leftOf(ring, 345, 0.01) == 1248 && leftOf(ring, 345, 0.5) == 426;
	let globe: MeshData = MeshData.empty();
	assert addSphere(globe, 1.0, WHITE, 32, 24).ok;
	assert leftOf(globe, 219, 0.01) == 1050 && leftOf(globe, 219, 0.5) == 216;
}

test "an open mesh keeps its border and loses its middle" {
	const less: MeshData = made(sheet(), 0.0, 0.1);
	assert less.vertexCount() == 40 && openEdges(less) == 40;
}

test "a seam where two faces have normals of their own stays closed" {
	let corner: MeshData = MeshData.empty();
	for (let face = 0; face < 2; face++) {
		const first: int32 = corner.vertexCount();
		for (let y = 0; y <= 8; y++) {
			for (let x = 0; x <= 8; x++) {
				const along: float32 = x as float32;
				const out: float32 = y as float32;
				const at: Vec3 = face == 0 ? vec3(along, out, 0.0) : vec3(along, 0.0, out);
				assert addVertex(corner, at, face == 0 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0), WHITE).ok;
			}
		}
		for (let y = 0; y < 8; y++) {
			for (let x = 0; x < 8; x++) {
				const i: int32 = first + y * 9 + x;
				const j: int32 = face == 0 ? i + 1 : i + 9;
				const k: int32 = face == 0 ? i + 9 : i + 1;
				assert addTriangle(corner, i, j, i + 10).ok && addTriangle(corner, i, i + 10, k).ok;
			}
		}
	}
	const border: int32 = openEdges(corner);
	const less: MeshData = made(corner, 0.0, 0.1);
	assert border == 48 && openEdges(less) == border;
	assert less.triangleCount() < corner.triangleCount() / 3;
}

test "a vertex that is left keeps all it carries" {
	let full: MeshData = MeshData.empty();
	assert addSphere(full, 1.0, WHITE, 24, 16).ok;
	const less: MeshData = made(full, 0.3, 0.1);
	const width: int32 = full.stride();
	assert less.stride() == width;
	for (let v = 0; v < less.vertexCount(); v++) {
		let found: boolean = false;
		for (let from = 0; from < full.vertexCount() && !found; from++) {
			found = true;
			for (let k = 0; k < width && found; k++) {
				found = less.vertices[v * width + k] == full.vertices[from * width + k];
			}
		}
		assert found;
	}
}

test "shares, errors and places that mean nothing are refused" {
	const full: MeshData = ball(1.0, 1);
	for (const keep of [-0.1, 1.1, NaN]) {
		const read = full.simplified({ keep: keep as float32, maxError: 0.1 });
		assert !read.ok && read.error == MeshError.SimplifyParameters;
	}
	const error = full.simplified({ keep: 0.5, maxError: -1.0 });
	assert !error.ok && error.error == MeshError.SimplifyParameters;
	let broken: MeshData = ball(1.0, 1);
	broken.vertices[0] = Infinity;
	const place = broken.simplified({ keep: 0.5, maxError: 0.1 });
	assert !place.ok && place.error == MeshError.PositionRange;
	assert made(MeshData.empty(), 0.5, 0.1).triangleCount() == 0;
}

// A ball with a plate that stands under it, and a model of two materials.
function documentOf(): GltfData {
	let data: GltfData = {
		skins: [], skinMeshes: [], morphs: [], meshes: [], meshMaterials: [], materials: [],
		textures: [], nodes: [], sceneRoots: [0, 2], animations: [],
	};
	let plate: MeshData = MeshData.empty();
	for (const p of [vec3(0.0, 0.0, 0.0), vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0)]) {
		if (!addVertex(plate, p, vec3(0.0, 0.0, 1.0), WHITE).ok) { unreachable; }
	}
	if (!addTriangle(plate, 0, 1, 2).ok) { unreachable; }
	for (const mesh of [ball(1.0, 3), plate, ball(1.0, 2), ball(0.5, 3)]) {
		const _index: int32 = addMesh(data, mesh, -1);
	}
	data.nodes.push({ name: "ball", mesh: 0, local: identityTransform(), children: [1] });
	data.nodes.push({ name: "plate", mesh: 1, local: identityTransform(), children: [] });
	data.nodes.push({
		name: "pair", mesh: -1, local: identityTransform(), children: [3, 4], primitives: 2,
	});
	data.nodes.push({ name: "pair_1", mesh: 2, local: identityTransform(), children: [] });
	data.nodes.push({ name: "pair_2", mesh: 3, local: identityTransform(), children: [] });
	return data;
}

// The triangles of every mesh an eye at `depth` draws, in the order of the meshes.
function drawnFrom(data: GltfData, depth: float32): Vec<int32> {
	const context = contextOf(data.meshes.length as int32, 1);
	let bindings: Vec<GltfMeshBinding> = [];
	for (let i = 0; i < data.meshes.length; i++) {
		context.meshData[i] = data.meshes[i];
		bindings.push({ mesh: context.meshAt(i), material: context.materialAt(0) });
	}
	const scene: Scene3D = Scene3D.create(context);
	if (!addGltfBoundNodes(scene, scene.rootId(), data, bindings).ok) { unreachable; }
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	let meshes: Vec<int32> = [];
	for (const item of items) {
		const pick = item.lod;
		if (pick === null) { meshes.push(item.mesh.index); continue; }
		const ratio = pick.screenRatioFor(item.world, vec3(0.0, 0.0, depth), 1.0, 1.0, 0.1, 1.0);
		if (!ratio.ok) { unreachable; }
		const range = pick.rangeFor(ratio.value);
		if (!range.ok) { unreachable; }
		if (range.value !== null) { meshes.push(item.mesh.index); }
	}
	meshes.sort((a, b) => a - b);
	let triangles: Vec<int32> = [];
	for (const mesh of meshes) { triangles.push(data.meshes[mesh].triangleCount()); }
	return move triangles;
}

test "a model that names no levels is given them, whole, and what stands under it stays" {
	let data: GltfData = documentOf();
	assert drawnFrom(data, 1.0).join(" ") == "512 1 128 512";
	const models = generateLevels(data, [
		{ keep: 0.5, maxError: 0.1 }, { keep: 0.5, maxError: 0.1 }, { keep: 0.25, maxError: 0.1 },
	]);
	assert models.ok && models.value == 2 && data.sceneRoots.length == 2;
	assert drawnFrom(data, 1.0).join(" ") == "512 1 128 512";
	assert drawnFrom(data, 5.0).join(" ") == "1 256 64 256";
	assert drawnFrom(data, 100.0).join(" ") == "1 256 64 256";
	assert drawnFrom(data, 1000.0).join(" ") == "1 128 32 128";
}

test "levels a document names, and a model that bends, are left as they are" {
	let data: GltfData = documentOf();
	data.nodes[0].skin = 0;
	data.nodes[2].morph = 0;
	const none = generateLevels(data, [{ keep: 0.5, maxError: 0.1 }]);
	assert none.ok && none.value == 0 && data.meshes.length == 4;
	let twice: GltfData = documentOf();
	const first = generateLevels(twice, [{ keep: 0.5, maxError: 0.1 }]);
	const meshes = twice.meshes.length;
	const second = generateLevels(twice, [{ keep: 0.5, maxError: 0.1 }]);
	assert first.ok && second.ok && second.value == 0 && twice.meshes.length == meshes;
}
