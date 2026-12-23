import { mkdir, readFileBytes, writeFile, writeFileBytes } from "std/fs";
import { Buffer } from "std/core/buffer";
import { imageCache } from "../assets/imageLoad";
import { FilterMode } from "../gpu/state";
import { useBasis } from "../assets/basis";
import { decodeKtx2With } from "../assets/ktx2";
import { LoadEntry, LoadState, settleLoads, whenSettled } from "../loader/load";
import { loadFile, releaseFile, resolveUrls } from "../loader/file";
import { composeTransform, inverseAffine } from "../math/math3d";
import { GltfData, GltfMaterialImport } from "../void3d/gltf";
import { GltfEntry, gltfCache, loadGltfFile, prefetchGltfFiles, releaseGltf } from "../void3d/gltfLoad";

const GLB = "tests/fixtures/gltf/texturedScene.glb";
const SPLIT = "tests/fixtures/gltf/texturedSplit.gltf";
const SCRATCH = "out/gltfLoadCheck";

// A local file is read on the pool, so a document settles later, as a fetched one does.
async function settled(entry: LoadEntry): Promise<void> {
	try { await entry.loaded; } catch (e) {}
}

function dataOf(entry: GltfEntry): GltfData {
	if (entry.loadState() != LoadState.Ready) { console.log(entry.error); }
	const data = entry.data;
	if (data === null) { unreachable; }
	return data;
}

async function failureOf(name: string, text: string): Promise<string> {
	const _made = mkdir(SCRATCH);
	if (!writeFile(`${SCRATCH}/${name}`, text).ok) { unreachable; }
	const entry = loadGltfFile(`${SCRATCH}/${name}`);
	await settled(entry);
	const why = entry.loadState() == LoadState.Failed ? entry.error : "";
	entry.releaseGltf();
	return why;
}

test "a .glb is ready with its image as an entry of its own, named by the file and the image" {
	const limit = imageCache().idleLimit;
	defer imageCache().limitIdle(limit);
	imageCache().limitIdle(0);
	const entry = loadGltfFile(GLB);
	await settled(entry);
	const data = dataOf(entry);
	assert data.meshes.length == 5 && data.textures.length == 1;
	assert data.textures[0].pixels.length == 0 && data.textures[0].filter == FilterMode.Nearest;
	const images = data.textureImages;
	if (images === null) { unreachable; }
	const image = images[0];
	if (image === null) { unreachable; }
	assert image.url == `${GLB}#Image0` && image.loadState() == LoadState.Ready;
	assert image.width > 0 && (image.pixels.length as int32) == image.width * image.height;
	entry.releaseGltf();
	assert entry.holders == 0 && entry.data === null;
	assert image.holders == 0 && image.pixels.length == 0;
}

test "one entry per URL and material import, over the same image entry" {
	const first = loadGltfFile(GLB);
	assert loadGltfFile(GLB) === first && first.holders == 2;
	const pbr = loadGltfFile(GLB, GltfMaterialImport.Pbr);
	await settled(first);
	await settled(pbr);
	assert pbr !== first && dataOf(pbr).materials[0].pbr !== null;
	assert dataOf(first).materials[0].pbr === null;
	const image = dataOf(first).textureImages![0]!;
	assert dataOf(pbr).textureImages![0]! === image && image.holders == 2;
	pbr.releaseGltf();
	first.releaseGltf();
	assert first.loadState() == LoadState.Ready && image.holders == 1;
	first.releaseGltf();
	assert image.holders == 0;
}

test "a .gltf loads the buffer and the image beside it, the image once for the textures sharing it" {
	const entry = loadGltfFile(SPLIT);
	await settled(entry);
	const data = dataOf(entry);
	assert data.textures.length == 2 && data.textures[1].filter == FilterMode.Linear;
	const images = data.textureImages;
	if (images === null) { unreachable; }
	assert images[0] === images[1];
	const image = images[0]!;
	assert image.url == "tests/fixtures/gltf/texturedSplit.png" && image.holders == 1;
	const whole = loadGltfFile(GLB);
	await settled(whole);
	assert dataOf(whole).meshes[0].vertices[7] == data.meshes[0].vertices[7];
	assert dataOf(whole).textureImages![0]!.pixels[1] == image.pixels[1];
	whole.releaseGltf();
	entry.releaseGltf();
}

test "an unheld document stays while its meshes fit the cache's limit" {
	gltfCache().limitIdle(1048576);
	const entry = loadGltfFile(GLB);
	await settled(entry);
	entry.releaseGltf();
	assert loadGltfFile(GLB) === entry && entry.byteSize() > 0;
	entry.releaseGltf();
	gltfCache().limitIdle(0);
	assert entry.data === null;
}

test "a prefetched document is the entry a later load returns" {
	const prefetched = prefetchGltfFiles([GLB]);
	const entry = loadGltfFile(GLB);
	await settled(entry);
	assert entry === prefetched[0] && entry.loadState() == LoadState.Ready;
	entry.releaseGltf();
	prefetched[0].releaseGltf();
	assert entry.holders == 0;
}

test "a document that cannot load fails naming the file or the image that stopped it" {
	const missing = loadGltfFile("tests/fixtures/gltf/missing.glb");
	await settled(missing);
	assert missing.loadState() == LoadState.Failed && missing.error.length > 0;
	missing.releaseGltf();
	assert (await failureOf("bad.gltf", "{ not json")).includes("bad.gltf");
	assert (await failureOf("buffer.gltf", "{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"uri\":\"gone.bin\",\"byteLength\":4}]}"))
		.includes(`${SCRATCH}/gone.bin`);
	assert (await failureOf("image.gltf", "{\"asset\":{\"version\":\"2.0\"},\"scenes\":[{\"nodes\":[]}],\"images\":[{\"uri\":\"gone.png\"}],\"textures\":[{\"source\":0}]}"))
		.includes(`${SCRATCH}/gone.png`);
}

test "a document whose image is missing fails by its name and keeps its meshes" {
	const _made = mkdir(SCRATCH);
	assert writeFile(`${SCRATCH}/oneGone.gltf`, "{\"asset\":{\"version\":\"2.0\"},\"scenes\":[{\"nodes\":[]}],\"images\":[{\"uri\":\"gone.png\"}],\"textures\":[{\"source\":0}]}").ok;
	const entry = loadGltfFile(`${SCRATCH}/oneGone.gltf`);
	await settled(entry);
	assert entry.state == LoadState.Failed && entry.error.includes("gone.png");
	assert dataHeld(entry) && entry.data!.textures.length == 1;
	entry.releaseGltf();
	assert !dataHeld(entry);
}

function dataHeld(entry: GltfEntry): boolean { return entry.data !== null; }

test "a texture whose only image is KTX2 draws a file of blocks, and names Basis when it holds that" {
	const _made = mkdir(SCRATCH);
	const read = readFileBytes("tests/fixtures/ktx2/gradientBc1.ktx2");
	assert read.ok;
	if (!read.ok) { return; }
	const bytes: uint8[] = [...read.value];
	assert writeFileBytes(`${SCRATCH}/wall.ktx2`, Buffer.from(bytes)).ok;
	bytes[12] = 0;
	assert writeFileBytes(`${SCRATCH}/basis.ktx2`, Buffer.from(bytes)).ok;
	const required = '"extensionsRequired":["KHR_texture_basisu"],';
	const named = '{"extensions":{"KHR_texture_basisu":{"source":0}}}';
	for (const texture of [named, '{"source":0}']) {
		assert writeFile(`${SCRATCH}/wall.gltf`,
			`{"asset":{"version":"2.0"},${required}"scenes":[{"nodes":[]}],"images":[{"uri":"wall.ktx2","mimeType":"image/ktx2"}],"textures":[${texture}]}`).ok;
		const entry = loadGltfFile(`${SCRATCH}/wall.gltf`);
		await settled(entry);
		assert entry.state == LoadState.Ready && entry.images.length == 1 && entry.images[0].blocks !== null;
		entry.releaseGltf();
	}
	assert (await failureOf("basis.gltf",
		`{"asset":{"version":"2.0"},${required}"scenes":[{"nodes":[]}],"images":[{"uri":"basis.ktx2"}],"textures":[${named}]}`))
		.includes("Basis Universal");
}

test "a texture with a PNG and a KTX2 image draws the PNG, and after useBasis the KTX2" {
	const _made = mkdir(SCRATCH);
	for (const file of ["png/alpha2x2.png", "ktx2/basis/etc1sOpaque.ktx2"]) {
		const read = readFileBytes(`tests/fixtures/${file}`);
		assert read.ok;
		if (!read.ok) { return; }
		assert writeFileBytes(`${SCRATCH}/both.${file.endsWith("png") ? "png" : "ktx2"}`, read.value).ok;
	}
	const document = '{"asset":{"version":"2.0"},"scenes":[{"nodes":[]}],"images":[{"uri":"both.png"},{"uri":"both.ktx2"}],' +
		'"textures":[{"source":0,"extensions":{"KHR_texture_basisu":{"source":1}}}]}';
	defer decodeKtx2With(null, null);
	for (const name of ["png", "basis"]) {
		if (name == "basis") { useBasis(); }
		assert writeFile(`${SCRATCH}/${name}First.gltf`, document).ok;
		const entry = loadGltfFile(`${SCRATCH}/${name}First.gltf`);
		await settled(entry);
		assert entry.state == LoadState.Ready && entry.images.length == 1;
		assert entry.images[0].width == (name == "png" ? 2 : 64);
		entry.releaseGltf();
	}
}

test "the files a document names are asked for where RFC 3986 puts them" {
	const _made = mkdir(SCRATCH);
	const named = ["a.bin", "/b.bin", "../c.bin", "./d/../e.bin", "//other.example/f.bin", "https://cdn.example/g.bin", "h%23i.bin"];
	const buffers = named.map((uri: string): string => `{"uri":"${uri}","byteLength":4}`).join(",");
	assert writeFile(`${SCRATCH}/named.gltf`, `{"asset":{"version":"2.0"},"buffers":[${buffers}]}`).ok;
	const asked: string[] = [];
	resolveUrls((url: string): string => {
		asked.push(url);
		return url.includes(".gltf") ? `${SCRATCH}/named.gltf` : `${SCRATCH}/gone.bin`;
	});
	defer resolveUrls((url: string): string => url);
	const entry = loadGltfFile("https://game.example/models/deep/root.gltf?v=2");
	await settled(entry);
	entry.releaseGltf();
	assert asked.slice(1).join(" ") == "https://game.example/models/deep/a.bin https://game.example/b.bin " +
		"https://game.example/models/c.bin https://game.example/models/deep/e.bin https://other.example/f.bin " +
		"https://cdn.example/g.bin https://game.example/models/deep/h%23i.bin";
	asked.length = 0;
	const local = loadGltfFile("../models/root.gltf");
	await settled(local);
	local.releaseGltf();
	assert asked.slice(1).join(" ") == "../models/a.bin /b.bin ../c.bin ../models/e.bin //other.example/f.bin " +
		"https://cdn.example/g.bin ../models/h#i.bin";
}

// Khronos glTF-Sample-Assets AnimatedMorphCube/glTF-Quantized (CC0), a cube from -0.01 to 0.01.
const QUANTIZED = "tests/fixtures/gltf/quantized/AnimatedMorphCube.gltf";

function near(a: float32, b: float32): boolean { return Math.abs(a - b) < 0.00001; }

test "a mesh of 16-bit positions and 8-bit normals is its cube, and its tiny scale is inverted" {
	const entry = loadGltfFile(QUANTIZED);
	await settled(entry);
	const data = dataOf(entry);
	const local = data.nodes[0].local;
	const mesh = data.meshes[0];
	const stride = mesh.vertices.length / 24;
	for (let i = 0; i < 24; i++) {
		const at = i * stride;
		for (const placed of [
			mesh.vertices[at] * local.scale.x + local.position.x,
			mesh.vertices[at + 1] * local.scale.y + local.position.y,
			mesh.vertices[at + 2] * local.scale.z + local.position.z,
		]) { assert near(Math.abs(placed) as float32, 0.01); }
		const normal = mesh.vertices[at + 3] ** 2 + mesh.vertices[at + 4] ** 2 + mesh.vertices[at + 5] ** 2;
		assert near(normal, 1.0);
	}
	const placing = composeTransform(local.position, local.rotation, local.scale);
	const back = placing * placing.inverseAffine();
	assert near(back.m11, 1.0) && near(back.m22, 1.0) && near(back.m33, 1.0);
	// In the mesh's own units, which run to 10932.
	assert Math.abs(back.m41) < 0.01 && Math.abs(back.m42) < 0.01 && Math.abs(back.m43) < 0.01;
	entry.releaseGltf();
}

test "evicting a .glb evicts the images inside it" {
	const first = loadGltfFile(GLB);
	await settled(first);
	const image = dataOf(first).textureImages![0]!;
	gltfCache().evict(GLB);
	const second = loadGltfFile(GLB);
	await settled(second);
	assert second !== first && dataOf(second).textureImages![0]! !== image;
	assert image.loadState() == LoadState.Ready;
	first.releaseGltf();
	second.releaseGltf();
}

// Pending for ever: whoever awaits it keeps the loader's own timer armed.
class Stalled extends LoadEntry {
	constructor() { super("stalled"); this.holders = 1; }
	letGo(): void { this.holders = 0; }
}

function pass(ms: float64): void {
	const until = performance.now() + ms;
	while (performance.now() < until) {}
}

// The wait that arms the loader's timer comes after the files in line: the walk is then at a file when the
// timer is due.
test "a document of two buffer files settles once in a frame while something else is awaited" {
	const _made = mkdir(SCRATCH);
	const positions: uint8[] = new Array<uint8>(36);
	const indices: uint8[] = [0, 0, 1, 0, 2, 0, 0, 0];
	assert writeFileBytes(`${SCRATCH}/two0.bin`, positions).ok && writeFileBytes(`${SCRATCH}/two1.bin`, indices).ok;
	assert writeFile(`${SCRATCH}/two.gltf`, `{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],` +
		`"meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1}]}],"accessors":[` +
		`{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[0,0,0]},` +
		`{"bufferView":1,"componentType":5123,"count":3,"type":"SCALAR"}],"bufferViews":[` +
		`{"buffer":0,"byteLength":36},{"buffer":1,"byteLength":6}],"buffers":[` +
		`{"uri":"two0.bin","byteLength":36},{"uri":"two1.bin","byteLength":8}]}`).ok;
	for (let round = 0; round < 20; round++) {
		const entry = loadGltfFile(`${SCRATCH}/two.gltf`);
		let heard = 0;
		entry.whenSettled((): void => { heard++; });
		const stalled = new Stalled();
		const _waiting = settled(stalled);
		for (let frame = 0; frame < 100 && heard == 0; frame++) {
			pass(17.0);
			settleLoads();
		}
		assert heard == 1 && entry.state == LoadState.Ready && dataOf(entry).meshes.length == 1;
		entry.releaseGltf();
		stalled.letGo();
	}
}

when (!emcc && !js) {
	test "the frame that finds a document's file arrived does not decode it" {
		for (const url of [GLB, SPLIT]) {
			const file = loadFile(url);
			await settled(file);
			const entry = loadGltfFile(url);
			assert entry.loadState() == LoadState.Pending && entry.data === null;
			await settled(entry);
			assert dataOf(entry).meshes.length > 0;
			entry.releaseGltf();
			releaseFile(file);
		}
	}

	test "a document let go while it is decoded is forgotten, and loads again" {
		const file = loadFile(GLB);
		await settled(file);
		const gone = loadGltfFile(GLB);
		assert gone.loadState() == LoadState.Pending;
		gone.releaseGltf();
		const again = loadGltfFile(GLB);
		await settled(again);
		assert again !== gone && gone.data === null && dataOf(again).meshes.length == 5;
		again.releaseGltf();
		releaseFile(file);
	}
}
