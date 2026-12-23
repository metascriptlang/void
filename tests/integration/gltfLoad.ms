import { gfxSetup } from "../../src/host/gpu";
import { contextGeneration, loseContext } from "../../src/gpu/door";
import { FilterMode, RenderState, Wrap } from "../../src/gpu/state";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { ImageEntry, imageCache, loadImage, releaseImage } from "../../src/assets/imageLoad";
import { LoadGroup, LoadState, settleLoads } from "../../src/loader/load";
import { GltfEntry, loadGltfFile, prefetchGltfFiles, releaseGltf } from "../../src/void3d/gltfLoad";
import { addGltfAssets, addGltfNodes, closeGltfAssets } from "../../src/void3d/gltfScene";
import { Material, MaterialKind } from "../../src/void3d/material";
import { MeshData, addTexturedQuad } from "../../src/void3d/meshData";
import {
	LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_LENGTH, MATERIAL_UNIFORM_SLOT, Program,
	UNLIT_MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, addImageTexture, addMaterial, addMeshData, releaseTexture, reserveUniforms,
	writeUniforms,
} from "../../src/void3d/draw";
import {
	NO_NODE_ID, NodeId3D, Scene3D, Transform3D, addGroup, addMeshNode, collectLights, refresh, remove, setAmbient,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { FORWARD_UNIFORM_LENGTH, ForwardRenderer, renderFrame } from "../../src/void3d/forwardRenderer";
import { voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureExit } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

when (emcc) {
	import { voidCheckCountFetches, voidCheckFetchCount, voidCheckHoldFetch, voidCheckLetFetchGo, voidCheckLoseWebGl } from "./imageLoad.h";
	const BESIDE = "";
	// The image's answer waits for showImage, so its absence lasts as many frames as the check needs.
	function countFetches(): void {
		voidCheckCountFetches();
		voidCheckHoldFetch(SPLIT_IMAGE);
	}
	function showImage(): void { voidCheckLetFetchGo(); }
	const HOLDS = true;
	const READS_IMAGES_AGAIN_AFTER_LOSS = false;
	// The browser takes a WebGL context back and gives a new one; WebGPU has no such call.
	function forceLoss(): void { if (voidCheckLoseWebGl() == 0) { loseContext(); } }
	function fetchedOnce(url: string): boolean { return voidCheckFetchCount(url) == 1; }
} else {
	const BESIDE = "tests/fixtures/gltf/";
	function countFetches(): void {}
	function showImage(): void {}
	const HOLDS = false;
	const READS_IMAGES_AGAIN_AFTER_LOSS = true;
	function forceLoss(): void { loseContext(); }
	function fetchedOnce(url: string): boolean { return true; }
}

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const GLB = BESIDE + "texturedScene.glb";
const SPLIT = BESIDE + "texturedSplit.gltf";
const SPLIT_IMAGE = BESIDE + "texturedSplit.png";
const BACKGROUND: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const BACKGROUND_RGB: int64 = 0x333333;
const RED: int64 = 0xFF0000;
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
// The red quadrant of the model's textured cube, and of the quad over the image alone.
const CUBE_RED: Vec3 = { x: -1.7, y: 0.3, z: 0.6 };
const QUAD_RED: Vec3 = { x: -0.3, y: 2.3, z: 0.0 };
const UNTEXTURED: Vec3 = { x: 0.4, y: 0.0, z: -0.6 };
const WHITE: int64 = 0xFFFFFF;
let readsBack: boolean = false;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + 5 * MATERIAL_UNIFORM_LENGTH + UNLIT_MATERIAL_UNIFORM_LENGTH);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let glb: GltfEntry | null = null;
let split: GltfEntry | null = null;
let alone: ImageEntry | null = null;
let model: NodeId3D = NO_NODE_ID;
let phase = 0;
let framesWithoutImage = 0;
let lostGeneration: int32 = -1;
let lostShown = false;
const group: LoadGroup = new LoadGroup("the scene");

function makeForward(): ForwardRenderer {
	const made = ForwardRenderer.create(context, BACKGROUND);
	if (made.ok) { return made.value; }
	unreachable;
}

// A browser gives the new context some frames after it took the old one, and none of them shows.
function lose(): void {
	lostGeneration = contextGeneration();
	forceLoss();
}

function stillLost(): boolean { return contextGeneration() == lostGeneration; }

function fail(why: string): void {
	console.log(`FAIL gltf load: phase ${phase}: ${why}`);
	phase = 9;
	voidCaptureExit(1);
}

function placeQuad(entry: ImageEntry): void {
	const texture = addImageTexture(context, entry, FilterMode.Nearest, Wrap.Clamp);
	if (!texture.ok) { fail(`the image texture was refused: ${texture.error.toString()}`); return; }
	const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, UNLIT_MATERIAL_UNIFORM_LENGTH);
	if (!block.ok || !writeUniforms(context, block.value, [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]).ok) { unreachable; }
	const material = addMaterial(context, {
		...Material.ofKind(Program.UnlitTextured, MaterialKind.Opaque), texture: texture.value, uniforms: block.value,
	});
	let mesh: MeshData = MeshData.withUvs();
	const built = addTexturedQuad(mesh, vec3(-0.6, 1.4, 0.0), vec3(0.6, 1.4, 0.0), vec3(0.6, 2.6, 0.0),
		vec3(-0.6, 2.6, 0.0), vec3(0.0, 0.0, 1.0), { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 });
	const uploaded = addMeshData(context, mesh);
	if (!material.ok || !built.ok || !uploaded.ok) { unreachable; }
	if (!addMeshNode(scene, scene.rootId(), Transform3D.identity(), uploaded.value, material.value).ok) { unreachable; }
	if (!releaseTexture(context, texture.value).ok) { unreachable; }
}

function init(): void {
	countFetches();
	gfxSetup();
	readsBack = voidCaptureBackend() != 0;
	imageCache().limitIdle(0);
	glb = prefetchGltfFiles([GLB])[0];
	split = loadGltfFile(SPLIT);
	const image = loadImage(SPLIT_IMAGE);
	alone = image;
	group.add(loadGltfFile(GLB));
	group.add(loadGltfFile(SPLIT));
	group.add(loadImage(SPLIT_IMAGE));
	placeQuad(image);
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.2, 0.0, 7.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.5, farPlane: 30.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0471975512 },
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function draw(view: CameraView): void {
	const _count = refresh(scene, items);
	if (!collectLights(scene, lights).ok) { unreachable; }
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (readsBack && voidCaptureGrab(0) == 0) { fail("readback failed"); }
}

function shows(view: CameraView, point: Vec3, want: int64): boolean {
	if (!readsBack) { return true; }
	const at = view.project(point, SCREEN, true);
	return (voidCapturePixel(0, at.x as int32, at.y as int32) >> 8) == want;
}

function mount(entry: GltfEntry): void {
	const data = entry.data;
	if (data === null) { fail("a ready entry has no data"); return; }
	const assets = addGltfAssets(context, data, {
		pass: RenderState.defaults(), block: [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0],
	});
	if (!assets.ok) { fail(`the model was refused: ${assets.error.toString()}`); return; }
	model = addGroup(scene, scene.rootId(), Transform3D.identity());
	if (!addGltfNodes(scene, model, data, assets.value.bindings).ok) { fail("the model's nodes were refused"); }
	closeGltfAssets(assets.value);
}

// The split document is drawn as soon as it is decoded, while its image is still on its way: one of
// the group's three is then whole, one half there and one not at all, which is half of them all.
function waiting(view: CameraView, whole: GltfEntry, parts: GltfEntry, image: ImageEntry): void {
	draw(view);
	if (HOLDS && !shows(view, CUBE_RED, BACKGROUND_RGB)) { fail("a textured mesh drew without its image"); return; }
	if (HOLDS && !shows(view, QUAD_RED, BACKGROUND_RGB)) { fail("a quad drew while its image was loading"); return; }
	if (settleLoads() != 0) { fail("no listener was added, yet one waits"); return; }
	if (model != NO_NODE_ID) {
		if (!shows(view, UNTEXTURED, WHITE)) { fail("a mesh without an image waited for one"); return; }
		framesWithoutImage++;
		if (framesWithoutImage == 1) { lose(); }
		if (framesWithoutImage < 3 && HOLDS) { return; }
		if (HOLDS && (group.loadState() != LoadState.Pending || group.progress() != 0.5)) {
			fail(`with one image missing the group is ${group.state as int32} at ${group.progress()}`);
			return;
		}
		showImage();
		phase = 1;
		return;
	}
	if (parts.loadState() == LoadState.Failed) { fail(parts.error); return; }
	if (HOLDS && parts.state == LoadState.Ready) { fail("the document is ready without its image"); return; }
	if (whole.loadState() != LoadState.Pending && parts.data !== null) { mount(parts); }
}

function arriving(whole: GltfEntry, parts: GltfEntry, image: ImageEntry): void {
	const _waiting = settleLoads();
	if (group.loadState() == LoadState.Pending) { return; }
	if (group.state != LoadState.Ready || group.progress() != 1.0) { fail(group.error); return; }
	if (parts.data!.textureImages![1]! !== image) { fail("the .gltf's image is not the entry of its own URL"); return; }
	for (const url of [GLB, SPLIT, SPLIT_IMAGE, BESIDE + "texturedSplit.bin"]) {
		if (!fetchedOnce(url)) { fail(`${url} was not fetched exactly once`); return; }
	}
	group.letGo();
	phase = 2;
}

function drawn(view: CameraView, whole: GltfEntry, parts: GltfEntry, image: ImageEntry): void {
	draw(view);
	if (READS_IMAGES_AGAIN_AFTER_LOSS && context.awaitedImages.length > 0) { return; }
	if (!shows(view, CUBE_RED, RED)) { fail("the model's texture does not draw"); return; }
	if (!shows(view, QUAD_RED, RED)) { fail("the quad does not draw its image once it arrived"); return; }
	if (!lostShown) {
		lostShown = true;
		lose();
		return;
	}
	const embedded = whole.data!.textureImages![0]!;
	whole.releaseGltf();
	if (embedded.holders != 0) { fail("a document nobody draws left its image held"); return; }
	parts.releaseGltf();
	image.releaseImage();
	if (image.holders != 2) { fail(`the model's two samplings and the quad hold the image ${image.holders} times, not twice`); return; }
	const _removed = remove(scene, model);
	phase = 3;
}

function frame(): void {
	const whole = glb;
	const parts = split;
	const image = alone;
	if (whole === null || parts === null || image === null || phase > 3) { return; }
	const view = viewOf();
	if (stillLost()) { draw(view); return; }
	if (phase == 0) { waiting(view, whole, parts, image); return; }
	if (phase == 1) { draw(view); arriving(whole, parts, image); return; }
	if (phase == 2) { drawn(view, whole, parts, image); return; }
	draw(view);
	if (image.holders != 1) { fail(`a frame after the model went the image is held ${image.holders} times, not by the quad alone`); return; }
	if (!shows(view, CUBE_RED, BACKGROUND_RGB)) { fail("a removed model still draws"); return; }
	if (!shows(view, QUAD_RED, RED)) { fail("the quad stopped drawing with the model gone"); return; }
	phase = 9;
	console.log(`PASS gltf load: the model drew ${HOLDS ? framesWithoutImage : 0} frames without its image and then with it, both across a lost context, each file was fetched once, and the model's holds went with it (pixels read: ${readsBack})`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
