import { mkdir, writeFile } from "std/fs";
import { imageCache } from "../assets/imageLoad";
import { FilterMode } from "../gpu/state";
import { LoadEntry, LoadState } from "../loader/load";
import { GltfData, GltfMaterialImport } from "../void3d/gltf";
import { GltfEntry, gltfCache, loadGltfFile, prefetchGltfFiles, releaseGltf } from "../void3d/gltfLoad";

import { embeddedFile } from "../loader/embedded";

embeddedFile(embeddedModel, "../../tests/fixtures/gltf/texturedScene.glb");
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
	const why = entry.loadState() == LoadState.Failed && entry.data === null ? entry.error : "";
	entry.releaseGltf();
	return why;
}

test "a .glb is ready with its image as an entry of its own, named by the file and the image" {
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

test "a document the program embedded loads as one beside it, its image under its own URL" {
	const entry = loadGltfFile(embeddedModel);
	assert entry.progress() == 1.0 && dataOf(entry).meshes.length == 5;
	assert dataOf(entry).textureImages![0]!.url == embeddedModel + "#Image0";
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
