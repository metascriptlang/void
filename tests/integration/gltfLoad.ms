import { gfxSetup } from "../../src/host/gpu";
import { FilterMode, RenderState, Wrap } from "../../src/gpu/state";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { ImageEntry, limitIdleImages, loadImage, releaseImage } from "../../src/assets/imageLoad";
import { LoadState, settleLoads } from "../../src/loader/load";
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
	import { voidCheckCountFetches, voidCheckFetchCount } from "./imageLoad.h";
	const BESIDE = "";
	function countFetches(): void { voidCheckCountFetches(); }
	function fetchedOnce(url: string): boolean { return voidCheckFetchCount(url) == 1; }
} else {
	const BESIDE = "tests/fixtures/gltf/";
	function countFetches(): void {}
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
let framesWaiting = 0;

function makeForward(): ForwardRenderer {
	const made = ForwardRenderer.create(context, BACKGROUND);
	if (made.ok) { return made.value; }
	unreachable;
}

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
	limitIdleImages(0);
	glb = prefetchGltfFiles([GLB])[0];
	split = loadGltfFile(SPLIT);
	const image = loadImage(SPLIT_IMAGE);
	alone = image;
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

function waiting(view: CameraView, whole: GltfEntry, parts: GltfEntry, image: ImageEntry): void {
	draw(view);
	if (!shows(view, CUBE_RED, BACKGROUND_RGB)) { fail("the model drew before it was mounted"); return; }
	if (image.state == LoadState.Pending) {
		framesWaiting++;
		if (!shows(view, QUAD_RED, BACKGROUND_RGB)) { fail("a quad drew while its image was loading"); return; }
	}
	if (settleLoads() != 0) { fail("no listener was added, yet one waits"); return; }
	const pending = whole.loadState() == LoadState.Pending || parts.loadState() == LoadState.Pending ||
		image.loadState() == LoadState.Pending;
	if (pending) { return; }
	if (whole.state != LoadState.Ready) { fail(whole.error); return; }
	if (parts.state != LoadState.Ready) { fail(parts.error); return; }
	if (loadGltfFile(GLB) !== whole) { fail("a load after the prefetch gave another entry"); return; }
	whole.releaseGltf();
	if (parts.data!.textureImages![1]! !== image) { fail("the .gltf's image is not the entry of its own URL"); return; }
	for (const url of [GLB, SPLIT, SPLIT_IMAGE, BESIDE + "texturedSplit.bin"]) {
		if (!fetchedOnce(url)) { fail(`${url} was not fetched exactly once`); return; }
	}
	mount(whole);
	phase = 1;
}

function drawn(view: CameraView, whole: GltfEntry, parts: GltfEntry, image: ImageEntry): void {
	draw(view);
	if (!shows(view, CUBE_RED, RED)) { fail("the model's texture does not draw"); return; }
	if (!shows(view, QUAD_RED, RED)) { fail("the quad does not draw its image once it arrived"); return; }
	const held = whole.data!.textureImages![0]!;
	whole.releaseGltf();
	parts.releaseGltf();
	image.releaseImage();
	if (held.holders != 1 || image.holders != 1) {
		fail(`the drawn textures hold ${held.holders} and ${image.holders}, not one each`);
		return;
	}
	const _removed = remove(scene, model);
	if (held.holders != 0) { fail("removing the model left its image held"); return; }
	phase = 2;
}

function frame(): void {
	const whole = glb;
	const parts = split;
	const image = alone;
	if (whole === null || parts === null || image === null || phase > 2) { return; }
	const view = viewOf();
	if (phase == 0) { waiting(view, whole, parts, image); return; }
	if (phase == 1) { drawn(view, whole, parts, image); return; }
	draw(view);
	if (!shows(view, CUBE_RED, BACKGROUND_RGB)) { fail("a removed model still draws"); return; }
	if (!shows(view, QUAD_RED, RED)) { fail("the quad stopped drawing with the model gone"); return; }
	phase = 9;
	console.log(`PASS gltf load: ${framesWaiting} frames drew without the assets, each file was fetched once, and the last holder freed the model's image (pixels read: ${readsBack})`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
