import { gfxSetup } from "../../src/host/gpu";
import { PixelFormat } from "../../src/gpu/door";
import { blockFormatOn } from "../../src/gpu/doorGpu.ms";
import { RenderState } from "../../src/gpu/state";
import { Vec3, vec3 } from "../../src/math/math3d";
import { LoadState, settleLoads } from "../../src/loader/load";
import { resolveUrls } from "../../src/loader/file";
import { GltfEntry, loadGltfFile, releaseGltf } from "../../src/void3d/gltfLoad";
import { addGltfAssets, addGltfNodes, closeGltfAssets } from "../../src/void3d/gltfScene";
import { LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH } from "../../src/void3d/gpu3d";
import { DrawContext, DrawItem } from "../../src/void3d/draw";
import {
	NO_NODE_ID, NodeId3D, Scene3D, Transform3D, addGroup, collectLights, refresh, remove, setAmbient,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { FORWARD_UNIFORM_LENGTH, ForwardRenderer, renderFrame } from "../../src/void3d/forwardRenderer";
import { voidCaptureBackend, voidCaptureExit, voidCaptureGrab, voidCapturePixel } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// A glTF quad whose only image is KTX2, beside the document and then inside a .glb. The image is a
// gradient, red 16 a texel to the right and green 32 a texel down (blockImage.ms), so one that is
// turned over, shifted or drawn from another mip reads otherwise at one of three points.
struct Spot {
	at: Vec3;
	want: int32[];
}

when (emcc) { const BESIDE = ""; } else { const BESIDE = "tests/fixtures/gltf/"; }
when (emcc) { const IMAGE_FROM = ""; } else { const IMAGE_FROM = "tests/fixtures/ktx2/"; }
const FILES: string[] = [BESIDE + "blockWall.gltf", BESIDE + "blockWall.glb"];
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const NEAR_ENOUGH: int32 = 16;
const context: DrawContext = DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH + 4 * MATERIAL_UNIFORM_LENGTH);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let entry: GltfEntry | null = null;
let model: NodeId3D = NO_NODE_ID;
let file = 0;
let done = false;

function makeForward(): ForwardRenderer {
	const made = ForwardRenderer.create(context, { x: 0.0, y: 0.0, z: 0.0, w: 1.0 });
	if (made.ok) { return made.value; }
	unreachable;
}

function finish(message: string, code: int32): void {
	console.log(message);
	done = true;
	voidCaptureExit(code);
}

function fail(why: string): void { finish(`FAIL gltf blocks: ${FILES[file]}: ${why}`, 1); }

function init(): void {
	gfxSetup();
	if (voidCaptureBackend() == 0) { fail("no capture backend"); return; }
	if (!blockFormatOn(PixelFormat.Bc1)) { fail("this device has no BC1"); return; }
	resolveUrls((url: string): string => url.endsWith(".ktx2") ? IMAGE_FROM + "gradientBc1.ktx2" : url);
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
	entry = loadGltfFile(FILES[file]);
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 2.2), yaw: 0.0, pitch: 0.0, nearPlane: 0.5, farPlane: 10.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0471975512 },
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function mount(loaded: GltfEntry): void {
	const data = loaded.data;
	if (data === null) { fail("a ready entry has no data"); return; }
	if (loaded.images.length != 1 || loaded.images[0].blocks === null) { fail("its image holds no blocks"); return; }
	const assets = addGltfAssets(context, data, {
		pass: RenderState.defaults(), block: [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0],
	});
	if (!assets.ok) { fail(`the model was refused: ${assets.error.toString()}`); return; }
	model = addGroup(scene, scene.rootId(), Transform3D.identity());
	if (!addGltfNodes(scene, model, data, assets.value.bindings).ok) { fail("the model's nodes were refused"); }
	closeGltfAssets(assets.value);
}

function draw(view: CameraView): void {
	const _count = refresh(scene, items);
	if (!collectLights(scene, lights).ok) { unreachable; }
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); return; }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
}

function read(view: CameraView, point: Vec3): int32[] {
	const at = view.project(point, SCREEN, true);
	const rgb: int64 = voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
	return [((rgb >> 16) & 0xFF) as int32, ((rgb >> 8) & 0xFF) as int32, (rgb & 0xFF) as int32];
}

function frame(): void {
	const loaded = entry;
	if (loaded === null || done) { return; }
	const _waiting = settleLoads();
	const view = viewOf();
	if (loaded.loadState() == LoadState.Pending) { draw(view); return; }
	if (loaded.state == LoadState.Failed) { fail(loaded.error); return; }
	mount(loaded);
	if (done) { return; }
	draw(view);
	if (done) { return; }
	const spots: Spot[] = [
		{ at: vec3(0.0, 0.0, 0.0), want: [120, 112, 128] },
		{ at: vec3(0.5, 0.0, 0.0), want: [184, 112, 128] },
		{ at: vec3(0.0, 0.5, 0.0), want: [120, 48, 128] },
	];
	for (const spot of spots) {
		const got = read(view, spot.at);
		if (got.some((value: int32, i: number): boolean => Math.abs(value - spot.want[i as int32]) > NEAR_ENOUGH)) {
			fail(`at ${spot.at.x},${spot.at.y} it drew ${got.join(",")}, not ${spot.want.join(",")}`);
			return;
		}
	}
	console.log(`gltf blocks: ${loaded.url} drew ${spots.map((spot: Spot): string => read(view, spot.at).join(",")).join(" ")}`);
	const _removed = remove(scene, model);
	loaded.releaseGltf();
	file++;
	if (file < (FILES.length as int32)) { entry = loadGltfFile(FILES[file]); return; }
	finish(`PASS gltf blocks: ${FILES.join(" ")}`, 0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
