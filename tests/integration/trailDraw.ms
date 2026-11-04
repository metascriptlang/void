// PENDING3D: readback-held-trail-draw
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Mat4, Vec3, Vec4, vec3, identity } from "../../src/math/math3d";
import { FilterMode, Wrap } from "../../src/gpu/state";
import { Material, UniformBlock } from "../../src/void3d/material";
import {
	MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addDynamicMeshData, addMaterial, addTexture, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { TextureId, TextureUploadError } from "../../src/void3d/texture";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, LightError, setAmbient, refresh, collectLights,
} from "../../src/void3d/scene";
import {
	Trail, TrailNode, TrailSettings, TrailError, trail, sampleTrail, trailMeshData, addTrailNode,
	writeTrailNode,
} from "../../src/void3d/trail";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame as renderForward,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const RED_TEXEL: uint32 = 0xFF0000FF;
const STEP: float32 = 0.25;
const SECONDS_PER_STEP: float64 = 0.1;
const FIRST_VERTICES: int32 = 16;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_TRAIL_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let path: Trail = makeTrail();
let drawn: TrailNode | null = null;
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let samples: int32 = 0;
let stage: int32 = 0;
let failures: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL trail draw: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function stop(message: string): void {
	console.log(`FAIL trail draw: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function makeTrail(): Trail {
	const made: Result<Trail, TrailError> = Trail.create({
		...TrailSettings.defaults(), duration: 10.0, sizeStart: 1.0, sizeEnd: 1.0,
	});
	if (made.ok) { return made.value; }
	unreachable;
}

function redTexture(): TextureId {
	const uploaded: Result<TextureId, TextureUploadError> = addTexture(context, {
		pixels: [RED_TEXEL], width: 1, height: 1, filter: FilterMode.Nearest, wrap: Wrap.Clamp,
	});
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function init(): void {
	gfxSetup();
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { unreachable; }
	const values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const made: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.trail(redTexture()), uniforms: reserved.value,
	});
	if (!made.ok) { stop(`the trail material was refused: ${made.error.toString()}`); }
	if (!made.ok) { return; }
	const template = trailMeshData(FIRST_VERTICES);
	if (!template.ok) { unreachable; }
	const mesh: Result<MeshId, MeshUploadError> = addDynamicMeshData(context, template.value);
	if (!mesh.ok) { stop(`the trail mesh was refused: ${mesh.error.toString()}`); }
	if (!mesh.ok) { return; }
	const node: Result<TrailNode, TrailError> = addTrailNode(scene, mesh.value, made.value);
	if (!node.ok) { stop(`addTrailNode refused: ${node.error.toString()}`); }
	if (node.ok) { drawn = node.value; }
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
}

function walkTo(lastX: float32): float64 {
	let time: float64 = 0.0;
	while (true) {
		const x: float32 = -2.0 + STEP * (samples as float32);
		if (x > lastX + 0.001) { return time; }
		let world: Mat4 = identity();
		world.m41 = x;
		time = SECONDS_PER_STEP * (samples as float64);
		if (!sampleTrail(path, world, time).ok) { stop(`sampleTrail refused x ${x}`); }
		samples = samples + 1;
	}
}

function write(time: float64, elements: int32): void {
	if (control) { return; }
	let node: TrailNode | null = drawn;
	if (node === null) { unreachable; }
	const written: Result<int32, TrailError> = writeTrailNode(scene, node, path, time);
	if (!written.ok) { fail(`writeTrailNode refused: ${written.error.toString()}`); }
	if (written.ok && written.value != elements) {
		fail(`the ribbon has ${written.value} indices, not ${elements}`);
	}
	drawn = node;
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 4.0, 4.0), yaw: 0.0, pitch: 0.785398,
		nearPlane: 0.1, farPlane: 20.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false,
		},
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function rgbAt(view: CameraView, point: Vec3): int64 {
	const at: Vec3 = view.project(point, SCREEN, true);
	return voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
}

function isRed(rgb: int64): boolean {
	return ((rgb >> 16) & 0xFF) > 200 && ((rgb >> 8) & 0xFF) < 60 && (rgb & 0xFF) < 60;
}

function isBackground(rgb: int64): boolean {
	const red: int64 = (rgb >> 16) & 0xFF;
	const green: int64 = (rgb >> 8) & 0xFF;
	return red >= 49 && red <= 53 && green >= 49 && green <= 53;
}

function check(view: CameraView): void {
	const early: int64 = rgbAt(view, vec3(-1.0, 0.0, 0.0));
	const late: int64 = rgbAt(view, vec3(1.0, 0.0, 0.0));
	const aside: int64 = rgbAt(view, vec3(-1.0, 0.0, 0.8));
	console.log(`trail draw: frame ${stage} at x -1 ${early}, at x 1 ${late}, beside ${aside}`);
	if (!isRed(early)) { fail(`the ribbon did not cover its first stretch: ${early}`); }
	if (stage == 0 && !isBackground(late)) {
		fail(`the first write drew past its last point: ${late}`);
	}
	if (stage == 1 && !isRed(late)) {
		fail(`the ribbon did not cover the stretch of its second write: ${late}`);
	}
	if (!isBackground(aside)) { fail(`the ribbon drew wider than its size: ${aside}`); }
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (stage == 0) {
		write(walkTo(0.0), 42);
	} else {
		write(walkTo(2.0), 90);
	}
	if (refresh(scene, items) != 1) { fail("the scene does not draw its trail node"); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	const rendered: Result<int32, ForwardError> =
		renderForward(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!rendered.ok) { fail(`forward refused: ${rendered.error.toString()}`); }
	const readable: boolean = voidCaptureBackend() != 0;
	if (readable) {
		if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
		check(view);
	}
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	if (failures > 0) { voidCaptureExit(1); }
	if (!readable) {
		console.log(`trail draw: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS trail draw: two writes of a trail cover the ground they walked, " +
		"one unit wide");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
