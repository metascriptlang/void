import { gfxSetup } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { RenderState } from "../../src/gpu/state";
import { loadGltf } from "../../src/void3d/gltf";
import { addGltfAssets, addGltfNodes, closeGltfAssets } from "../../src/void3d/gltfScene";
import {
	MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import { DrawContext, DrawItem } from "../../src/void3d/draw";
import { Scene3D, closeScene, collectLights, refresh, setAmbient } from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import {
	ForwardRenderer, FORWARD_UNIFORM_LENGTH, closeForward, renderFrame,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

struct Stage {
	distance: float32;
	lower: string;
	upper: string;
}

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const LOWER: Vec3 = { x: 0.25, y: 0.25, z: 0.0 };
const UPPER: Vec3 = { x: 0.75, y: 0.75, z: 0.0 };
const LIT: int64 = 128;
const LOWER_HALF: Vec<uint32> = [0, 0, 0, 1, 0, 0, 0, 1, 0];
const UPPER_HALF: Vec<uint32> = [1, 1, 0, 0, 1, 0, 1, 0, 0];
const TOWARD_EYE: Vec<uint32> = [0, 0, 1, 0, 0, 1, 0, 0, 1];
// The finest level is the red lower half of a square, the middle one both halves in green and
// yellow, the last the blue upper half.
const STAGES: Vec<Stage> = [
	{ distance: 0.8, lower: "red", upper: "nothing" },
	{ distance: 2.0, lower: "green", upper: "yellow" },
	{ distance: 10.0, lower: "nothing", upper: "blue" },
	{ distance: 100.0, lower: "nothing", upper: "nothing" },
	{ distance: 0.8, lower: "red", upper: "nothing" },
];
// 1 loads the three nodes without MSFT_lod, 2 without the coverage that hides the model.
const control: int32 = voidCaptureEnvInt("VOID_GLTF_LEVELS_CONTROL", 0);
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + 4 * MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL gltf levels: stage ${stage}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made = ForwardRenderer.create(context, BLACK);
	if (made.ok) { return made.value; }
	unreachable;
}

function bufferOf(): Vec<uint8> {
	let bytes: Vec<uint8> = [];
	for (const values of [LOWER_HALF, UPPER_HALF, TOWARD_EYE]) {
		for (const value of values) {
			const word: uint32 = value == 0 ? 0 : 0x3F800000;
			for (let shift = 0; shift < 32; shift += 8) {
				bytes.push(((word >> (shift as uint32)) & 0xFF) as uint8);
			}
		}
	}
	return bytes;
}

function materialOf(red: int32, green: int32, blue: int32): string {
	return `{"pbrMetallicRoughness":{"metallicFactor":0,"baseColorFactor":[${red},${green},${blue},1]}}`;
}

function primitiveOf(position: int32, material: int32): string {
	return `{"attributes":{"POSITION":${position},"NORMAL":2},"material":${material}}`;
}

function documentOf(): string {
	const lod: string = control == 1 ? "" : ',"extensions":{"MSFT_lod":{"ids":[1,2]}}';
	const coverage: string = control == 2 ? "" : ',"extras":{"MSFT_screencoverage":[0.5,0.2,0.01]}';
	const roots: string = control == 1 ? "0,1,2" : "0";
	const accessor = (view: int32): string =>
		`{"bufferView":${view},"componentType":5126,"count":3,"type":"VEC3"}`;
	const range = (at: int32): string => `{"buffer":0,"byteOffset":${at * 36},"byteLength":36}`;
	return `{"asset":{"version":"2.0"},"scenes":[{"nodes":[${roots}]}],` +
		`"nodes":[{"mesh":0${lod}${coverage}},{"mesh":1},{"mesh":2}],` +
		`"meshes":[{"primitives":[${primitiveOf(0, 0)}]},` +
		`{"primitives":[${primitiveOf(0, 1)},${primitiveOf(1, 2)}]},` +
		`{"primitives":[${primitiveOf(1, 3)}]}],` +
		`"materials":[${materialOf(1, 0, 0)},${materialOf(0, 1, 0)},${materialOf(1, 1, 0)},` +
		`${materialOf(0, 0, 1)}],"accessors":[${accessor(0)},${accessor(1)},${accessor(2)}],` +
		`"bufferViews":[${range(0)},${range(1)},${range(2)}],"buffers":[{"byteLength":108}]}`;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	if (control < 0 || control > 2) { fail("unknown control"); }
	gfxSetup();
	const data = loadGltf(documentOf(), bufferOf());
	if (!data.ok) { fail(`document ${data.error.toString()}`); unreachable; }
	const assets = addGltfAssets(context, data.value, {
		pass: RenderState.defaults(), block: [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0],
	});
	if (!assets.ok) { fail(`assets ${assets.error.toString()}`); unreachable; }
	const added = addGltfNodes(scene, scene.rootId(), data.value, assets.value.bindings);
	if (!added.ok) { fail(`nodes ${added.error.toString()}`); unreachable; }
	closeGltfAssets(assets.value);
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
}

function viewFrom(distance: float32): CameraView {
	const camera: Camera3D = {
		position: vec3(0.5, 0.5, distance), yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 256.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.01, snap: false },
	};
	const resolved = camera.resolve(WIDTH, HEIGHT);
	if (resolved.ok) { return resolved.value; }
	unreachable;
}

function colourAt(view: CameraView, point: Vec3): string {
	const p: Vec3 = view.project(point, SCREEN, true);
	const rgb: int64 = voidCapturePixel(0, p.x as int32, p.y as int32) >> 8;
	const red: boolean = ((rgb >> 16) & 255) > LIT;
	const green: boolean = ((rgb >> 8) & 255) > LIT;
	const blue: boolean = (rgb & 255) > LIT;
	if (red && green && blue) { return "white"; }
	if (blue) { return red || green ? "mixed" : "blue"; }
	if (red) { return green ? "yellow" : "red"; }
	return green ? "green" : "nothing";
}

function frame(): void {
	const wanted: Stage = STAGES[stage];
	refresh(scene, items);
	const view: CameraView = viewFrom(wanted.distance);
	view.writeCameraBlock(cameraValues);
	if (!collectLights(scene, lights).ok) { unreachable; }
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`renderer ${drawn.error.toString()}`); unreachable; }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	const lower: string = colourAt(view, LOWER);
	const upper: string = colourAt(view, UPPER);
	if (lower != wanted.lower || upper != wanted.upper) {
		fail(`the halves are ${lower} and ${upper}, not ${wanted.lower} and ${wanted.upper}`);
	}
	console.log(`gltf levels: stage ${stage}, ${lower} and ${upper}, ${drawn.value} drawn`);
	stage++;
	if (stage < STAGES.length) { return; }
	closeScene(scene);
	closeForward(forward);
	if (context.liveMeshes() != 0 || context.liveMaterials() != 0) {
		fail(`closing left ${context.liveMeshes()} meshes and ${context.liveMaterials()} materials`);
	}
	console.log("PASS gltf levels: one level at a time, none past the last, the finest again");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
