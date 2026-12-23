import { gfxSetup } from "../../src/host/gpu";
import { Vec4, vec3 } from "../../src/math/math3d";
import { Face, RenderState } from "../../src/gpu/state";
import { Material, Phase } from "../../src/void3d/material";
import { MeshData, Rgba, addVertex, addTriangle } from "../../src/void3d/meshData";
import {
	Program, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import {
	Scene3D, Transform3D, addMeshNode, setAmbient, refresh, collectLights,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import {
	ForwardRenderer, FORWARD_HDR_UNIFORM_LENGTH, FORWARD_OUTLINE_UNIFORM_LENGTH, closeForward,
	renderFrame, setFxaa, setOutlineBlend,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
	voidCaptureSlotsDiffer,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// One white triangle with a slanted side on black. Drawn plainly each pixel is black or white; with
// FXAA those along the side are between. The third frame turns it off and must draw the first again.
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const LEAST_BLENDED: int32 = 60;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
// 0 draws into the shown colours, 1 into an HDR target, 2 with the outline on.
const kind: int32 = voidCaptureEnvInt("VOID_FXAA_CASE", 0);
// 1 never turns it on, 2 never turns it off.
const control: int32 = voidCaptureEnvInt("VOID_FXAA_CONTROL", 0);
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_HDR_UNIFORM_LENGTH + FORWARD_OUTLINE_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
let renderer: ForwardRenderer | null = null;
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let epoch: int32 = 0;
let before: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL forward FXAA: case ${kind}, frame ${stage}: ${message}`);
	voidCaptureExit(1);
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const made = kind == 1 ?
		ForwardRenderer.createHdr(context, BLACK) : ForwardRenderer.create(context, BLACK);
	if (!made.ok) { fail(`create ${made.error.toString()}`); unreachable; }
	renderer = made.value;
	if (kind == 2) { setOutlineBlend(made.value, 0.01); }
	const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	const values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!writeUniforms(context, block.value, values).ok) { unreachable; }
	const material = addMaterial(context, {
		...Material.plain(Program.Lit, RenderState.defaults().withCulling(Face.None), Phase.Opaque),
		uniforms: block.value,
	});
	let data: MeshData = MeshData.empty();
	for (const p of [vec3(-1.2, -0.9, 0.0), vec3(1.2, -0.9, 0.0), vec3(0.5, 0.9, 0.0)]) {
		if (!addVertex(data, p, vec3(0.0, 0.0, 1.0), WHITE).ok) { unreachable; }
	}
	if (!addTriangle(data, 0, 1, 2).ok) { unreachable; }
	const mesh = addMeshData(context, data);
	if (!mesh.ok || !material.ok) { unreachable; }
	if (!addMeshNode(
		scene, scene.rootId(), Transform3D.identity(), mesh.value, material.value).ok) {
		unreachable;
	}
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 10.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.01, snap: false },
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function blendedPixels(slot: int32): int32 {
	let count: int32 = 0;
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) {
			const green: int64 = (voidCapturePixel(slot, x, y) >> 16) & 255;
			if (green > 24 && green < 220) { count++; }
		}
	}
	return count;
}

function frame(): void {
	const forward: ForwardRenderer | null = renderer;
	if (forward === null) { unreachable; }
	const smoothed: boolean = stage == 1 || (stage == 2 && control == 2);
	setFxaa(forward, smoothed && control != 1);
	if (refresh(scene, items) != 1) { fail("the scene lost its mesh"); }
	if (!collectLights(scene, lights).ok) { unreachable; }
	viewOf().writeCameraBlock(cameraValues);
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`the renderer refused: ${drawn.error.toString()}`); }
	const slot: int32 = stage == 0 ? 0 : 1;
	if (voidCaptureGrab(slot) == 0) { fail("readback failed"); }
	if (stage == 0) { epoch = forward.targetEpoch; }
	if (forward.targetEpoch != epoch) { fail("the shown target was made again"); }
	const blended: int32 = blendedPixels(slot);
	console.log(`forward FXAA: case ${kind}, frame ${stage}, ${blended} pixels between`);
	if (stage == 0) { before = blended; }
	if (stage == 0 && blended != 0 && kind != 2) { fail(`${blended} pixels are blended without it`); }
	if (stage == 1 && blended < before + LEAST_BLENDED) {
		fail(`${blended} pixels along the side are between black and white, ${before} without it`);
	}
	stage++;
	if (stage < 3) { return; }
	if (voidCaptureSlotsDiffer() != 0) { fail("turned off, it does not draw the first frame"); }
	closeForward(forward);
	console.log(`PASS forward FXAA: case ${kind}, on it smooths the side, off it leaves no trace`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
