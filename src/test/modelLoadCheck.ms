import { ensureDir, readFileBytes, removeAll, writeFile, writeFileBytes } from "std/fs";
import { pid } from "std/process";
import { Buffer } from "std/core/buffer";
import { imageCache } from "../assets/imageLoad";
import { LoadState } from "../loader/load";
import { GltfData, GltfMaterialImport } from "../void3d/gltf";
import { ModelEntry, loadModelFile, modelCache, prefetchModelFiles, releaseModel } from "../void3d/modelLoad";
import { useFbx } from "../void3d/fbx";
import { drawnCorners, volumeOf } from "./modelPose";
import { settled } from "./loadHelpers";

const CRATE = "tests/fixtures/obj/crate.obj";
const EMBEDDED = "tests/fixtures/fbx/blender_293_embedded_textures_7400_binary.fbx";
const SCRATCH = `out/modelLoadCheck/${pid}`;
const TRIANGLE = "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nusemtl a\nf 1/1 2/2 3/3\n";

async function written(name: string, text: string): Promise<ModelEntry> {
	const _made = ensureDir(SCRATCH);
	const _wrote = writeFile(`${SCRATCH}/${name}`, text);
	const entry = loadModelFile(`${SCRATCH}/${name}`);
	await settled(entry);
	return entry;
}

function dataOf(entry: ModelEntry): GltfData {
	if (entry.loadState() != LoadState.Ready) { console.log(entry.error); }
	const data = entry.data;
	if (data === null) { unreachable; }
	return data;
}

test "an OBJ is ready with its library's materials and the image beside it" {
	const limit = imageCache().idleLimit;
	defer imageCache().limitIdle(limit);
	imageCache().limitIdle(0);
	const entry = loadModelFile(CRATE, GltfMaterialImport.Pbr);
	assert loadModelFile(CRATE, GltfMaterialImport.Pbr) === entry && entry.holders == 2;
	await settled(entry);
	assert entry.loadState() == LoadState.Ready && entry.progress() == 1.0;
	const data = dataOf(entry);
	assert data.materials.length == 2 && data.materials[0].name == "wood" && data.materials[1].name == "iron";
	const iron = data.materials[1].pbr;
	assert iron !== null && Math.abs(iron.roughness - 0.4) < 0.0001 && iron.metallic == 1.0;
	assert Math.abs(volumeOf(drawnCorners(data)) - 1.0) < 0.0001;
	assert entry.images.length == 1 && entry.images[0].url == "tests/fixtures/png/alpha2x2.png";
	assert entry.images[0].width == 2 && entry.leftOut.length == 0;
	entry.releaseModel();
	assert entry.data !== null;
	entry.releaseModel();
	assert entry.data === null && entry.holders == 0;
}

test "a missing library or image is named, and the model is drawn without it" {
	const bare = await written("bare.obj", "mtllib none.mtl\n" + TRIANGLE);
	assert bare.loadState() == LoadState.Failed && bare.error.includes(`${SCRATCH}/none.mtl`);
	assert bare.data !== null && bare.data?.meshes.length == 1;
	bare.releaseModel();

	assert ensureDir(SCRATCH).ok;
	assert writeFile(`${SCRATCH}/a.mtl`, "newmtl a\nmap_Kd none.png\n").ok;
	const plain = await written("plain.obj", "mtllib a.mtl\n" + TRIANGLE);
	assert plain.loadState() == LoadState.Failed && plain.error.includes(`${SCRATCH}/none.png`) && plain.data !== null;
	plain.releaseModel();
}

test "an image whose path starts like an embedded one's name is still a path" {
	assert ensureDir(SCRATCH).ok;
	assert writeFile(`${SCRATCH}/inside.mtl`, "newmtl a\nmap_Kd embedded:none\n").ok;
	const entry = await written("inside.obj", "mtllib inside.mtl\n" + TRIANGLE);
	assert entry.loadState() == LoadState.Failed && entry.error.includes("embedded:none") && entry.data !== null;
	entry.releaseModel();
}

test "an image written on another machine's path is found beside the model" {
	const read = readFileBytes("tests/fixtures/png/alpha2x2.png");
	assert read.ok;
	if (!read.ok) { return; }
	assert ensureDir(SCRATCH).ok;
	assert writeFileBytes(`${SCRATCH}/near.png`, Buffer.from([...read.value])).ok;
	assert writeFile(`${SCRATCH}/far.mtl`, "newmtl a\nmap_Kd ..\\..\\artist\\work\\near.png\n").ok;
	const entry = await written("far.obj", "mtllib far.mtl\n" + TRIANGLE);
	assert entry.loadState() == LoadState.Ready && entry.images.length == 1;
	assert entry.images[0].url == `${SCRATCH}/near.png`;
	const images = dataOf(entry).textureImages;
	assert images !== null && images[0] === entry.images[0];
	entry.releaseModel();
}

test "a broken model fails by its URL and its reason" {
	const entry = await written("broken.obj", "v 0 0 0\nf 1 2 3\n");
	assert entry.loadState() == LoadState.Failed && entry.data === null;
	assert entry.error.includes("broken.obj") && entry.error.includes("line 2: a face names vertex 2 of 1");
	entry.releaseModel();
	assert removeAll(SCRATCH).ok;
}

test "an FBX asks for useFbx, and then its images are entries inside the file" {
	const early = loadModelFile(EMBEDDED);
	await settled(early);
	assert early.loadState() == LoadState.Failed && early.error.includes("call useFbx()");
	early.releaseModel();

	useFbx();
	const entry = prefetchModelFiles([EMBEDDED])[0];
	await settled(entry);
	assert dataOf(entry).materials.length == 1 && entry.images.length == 2;
	for (const image of entry.images) {
		assert image.url.startsWith(`${EMBEDDED}#Image`) && image.loadState() == LoadState.Ready && image.width > 0;
	}
	assert entry.leftOut.length > 0;
	entry.releaseModel();
	assert modelCache().peek(EMBEDDED) === null;
}
