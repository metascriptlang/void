import { vec3 } from "../math/math3d";
import { DrawItem } from "../void3d/draw";
import { GltfData, GltfError, loadGltf, loadGltfDetailed } from "../void3d/gltf";
import { addGltfBoundNodes, GltfMeshBinding, GltfNodeBinding } from "../void3d/gltfScene";
import { levelsFrom } from "../void3d/gltfLevels";
import { rangeFor, screenRatioFor } from "../void3d/meshLod";
import { Scene3D, refresh, rootId, worldOf } from "../void3d/scene";
import { contextOf, meshAt, materialAt } from "./drawHelpers";
import { approx } from "./helpers";

const TRIANGLE: Vec<float32> = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0];
const NORMALS: Vec<float32> = [0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0];

function bufferOf(): Vec<uint8> {
	let bytes: Vec<uint8> = [];
	for (const values of [TRIANGLE, NORMALS]) {
		for (const value of values) {
			const word: uint32 = value == 0.0 ? 0 : 0x3F800000;
			for (let shift = 0; shift < 32; shift += 8) {
				bytes.push(((word >> (shift as uint32)) & 0xFF) as uint8);
			}
		}
	}
	return bytes;
}

// Three meshes of one triangle; `nodes` and `roots` are the document's.
function documentOf(nodes: string, roots: string): string {
	const primitive: string = '{"attributes":{"POSITION":0,"NORMAL":1}}';
	const one: string = '{"primitives":[' + primitive + ']}';
	const two: string = '{"primitives":[' + primitive + ',' + primitive + ']}';
	return '{"asset":{"version":"2.0"},"scenes":[{"nodes":[' + roots + ']}],"nodes":[' + nodes +
		'],"meshes":[' + one + ',' + two + ',' + one + '],"accessors":[' +
		'{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},' +
		'{"bufferView":1,"componentType":5126,"count":3,"type":"VEC3"}],"bufferViews":[' +
		'{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":36}],' +
		'"buffers":[{"byteLength":72}]}';
}

const LEVELED: string = '{"name":"tree","mesh":0,"translation":[5,0,0],"extensions":{"MSFT_lod":' +
	'{"ids":[1,2]}},"extras":{"MSFT_screencoverage":[0.5,0.2,0.01]}},' +
	'{"name":"middle","mesh":1,"translation":[5,0,0]},{"name":"far","mesh":2,"translation":[5,2,0]}';

function loaded(nodes: string, roots: string): GltfData {
	const read = loadGltf(documentOf(nodes, roots), bufferOf());
	if (!read.ok) { unreachable; }
	return read.value;
}

function sceneOf(data: GltfData): Scene3D {
	const context = contextOf(data.meshes.length as int32, 1);
	for (let i = 0; i < data.meshes.length; i++) { context.meshData[i] = data.meshes[i]; }
	return Scene3D.create(context);
}

function placed(scene: Scene3D, data: GltfData): GltfNodeBinding {
	let bindings: Vec<GltfMeshBinding> = [];
	for (let i = 0; i < data.meshes.length; i++) {
		bindings.push({ mesh: scene.context.meshAt(i), material: scene.context.materialAt(0) });
	}
	const added = addGltfBoundNodes(scene, scene.rootId(), data, bindings);
	if (!added.ok) { unreachable; }
	return added.value;
}

// The meshes an eye at `depth` before the model draws.
function drawnFrom(scene: Scene3D, depth: float32): Vec<int32> {
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	let drawn: Vec<int32> = [];
	for (const item of items) {
		const pick = item.lod;
		if (pick === null) { drawn.push(item.mesh.index); continue; }
		const ratio = pick.screenRatioFor(
			item.world, vec3(5.5, 0.5, depth), 1.0, 1.0, 0.1, 1.0);
		if (!ratio.ok) { unreachable; }
		const range = pick.rangeFor(ratio.value);
		if (!range.ok) { unreachable; }
		if (range.value !== null) { drawn.push(item.mesh.index); }
	}
	return move drawn;
}

function same(a: Vec<int32>, b: Vec<int32>): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

test "MSFT_lod draws one level at a time, by its coverage, and nothing past the last" {
	const data: GltfData = loaded(LEVELED, "0");
	const scene = sceneOf(data);
	const _nodes = placed(scene, data);
	const radius: float32 = Math.sqrt(0.5) as float32;
	assert same(drawnFrom(scene, radius / 0.6), [0]);
	assert same(drawnFrom(scene, radius / 0.3), [1, 2]);
	assert same(drawnFrom(scene, radius / 0.1), [3]);
	assert same(drawnFrom(scene, radius / 0.005), []);
}

test "a lower level listed among the scene's roots is drawn as a level alone" {
	const data: GltfData = loaded(LEVELED, "0,1,2");
	assert data.sceneRoots.length == 1;
	const scene = sceneOf(data);
	const _nodes = placed(scene, data);
	assert same(drawnFrom(scene, 0.5), [0]);
}

test "a lower level stands where the file places it, beside the finest" {
	const data: GltfData = loaded(LEVELED, "0");
	const scene = sceneOf(data);
	const nodes = placed(scene, data);
	let items: Vec<DrawItem> = [];
	const _synced = refresh(scene, items);
	const far = scene.worldOf(nodes.nodes[2]);
	assert far.ok && approx(far.value.m41, 5.0) && approx(far.value.m42, 2.0);
}

test "siblings named by level are levels, and other names are left as they are" {
	const named: string = '{"name":"rock_LOD0","mesh":0},{"name":"rock_LOD1","mesh":2},' +
		'{"name":"rock","mesh":0},{"name":"sign_LOD1","mesh":2}';
	const data: GltfData = loaded(named, "0,1,2,3");
	const levels = data.nodes[0].levels;
	assert levels !== null && same(levels.nodes, [1]) && levels.hiddenBelow == 0.0;
	assert levels !== null && levels.thresholds.length == 1 && levels.thresholds[0] == 0.5;
	assert same(data.sceneRoots, [0, 2, 3]) && data.nodes[3].levels === null;
	const twice: string = '{"name":"a_LOD0","mesh":0},{"name":"a_LOD1","mesh":2},' +
		'{"name":"a_LOD1","mesh":0}';
	assert loaded(twice, "0,1,2").sceneRoots.length == 3;
}

test "levels without a coverage halve from a half, and the last is never hidden" {
	const none = levelsFrom([4, 5, 6], []);
	assert none.thresholds.length == 3 && none.hiddenBelow == 0.0;
	assert none.thresholds[0] == 0.5 && none.thresholds[1] == 0.25 && none.thresholds[2] == 0.125;
	const short = levelsFrom([4, 5], [0.8]);
	assert short.thresholds[0] == 0.8 && short.thresholds[1] == 0.4 && short.hiddenBelow == 0.2;
	const rising = levelsFrom([4], [0.1, 0.3]);
	assert rising.thresholds[0] == 0.3 && rising.hiddenBelow == 0.3;
}

test "a level that names no other node of the document is refused by its place" {
	for (const ids of ["9", "0", "-1"]) {
		const wrong: string =
			'{"name":"tree","mesh":0,"extensions":{"MSFT_lod":{"ids":[' + ids + ']}}}';
		const read = loadGltfDetailed(documentOf(wrong, "0"), bufferOf());
		assert !read.ok && read.error.code == GltfError.BadReference;
	}
}

test "a model with levels inside a level draws the finest of the outer one" {
	const nested: string = '{"name":"a_LOD0","mesh":0,"children":[2,3]},{"name":"a_LOD1","mesh":2},' +
		'{"name":"b_LOD0","mesh":0},{"name":"b_LOD1","mesh":2}';
	const data: GltfData = loaded(nested, "0,1");
	assert data.nodes[0].levels === null && data.nodes[2].levels !== null;
	assert same(data.sceneRoots, [0]);
}
