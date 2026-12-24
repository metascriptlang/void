// A box on a floor in a forward frame with setScalableAo: under the light around it alone the floor
// at the box's foot darkens, and the open floor and the box's top keep their colour; under the sun
// alone nothing does. VOID_SAO_OFF=1 leaves it off, where the foot is as light as the open floor.
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, translation } from "../../src/math/math3d";
import { RenderState } from "../../src/gpu/state";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";
import { Material, MaterialKind, UniformBlock } from "../../src/void3d/material";
import {
	Program, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError, addMeshData, addMaterial,
	reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import { setCameraView } from "../../src/void3d/renderer";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame, setScalableAo,
} from "../../src/void3d/forwardRenderer";
import { AMBIENT_OCCLUSION_UNIFORM_LENGTH } from "../../src/void3d/ambientOcclusion";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { ScalableAoSettings } from "../../src/void3d/sao";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

enum Stage {
	Around,
	Sun,
	Done,
}

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const TOLERANCE: float32 = 3.0;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const FRAMES: int32 = 3;
const off: boolean = voidCaptureEnvInt("VOID_SAO_OFF", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + AMBIENT_OCCLUSION_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH,
);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: Stage = Stage.Around;
let frames: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL sao: ${stage.toString()}${off ? " off" : ""}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function upload(data: MeshData): MeshId {
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function face(ref data: MeshData, a: Vec3, b: Vec3, c: Vec3, d: Vec3, toward: Vec3): void {
	const built: Result<int32, MeshError> = addQuad(data, a, b, c, d, toward, WHITE);
	if (!built.ok) { fail(`a face was refused: ${built.error.toString()}`); }
}

function floor(): MeshId {
	let data: MeshData = MeshData.empty();
	face(data, vec3(-6.0, 0.0, 6.0), vec3(6.0, 0.0, 6.0), vec3(6.0, 0.0, -6.0), vec3(-6.0, 0.0, -6.0),
		vec3(0.0, 1.0, 0.0));
	return upload(data);
}

// A unit box standing on the floor, every face wound outward.
function box(): MeshId {
	let data: MeshData = MeshData.empty();
	const lo: float32 = -0.5;
	const hi: float32 = 0.5;
	face(data, vec3(lo, 0.0, hi), vec3(hi, 0.0, hi), vec3(hi, 1.0, hi), vec3(lo, 1.0, hi),
		vec3(0.0, 0.0, 1.0));
	face(data, vec3(hi, 0.0, lo), vec3(lo, 0.0, lo), vec3(lo, 1.0, lo), vec3(hi, 1.0, lo),
		vec3(0.0, 0.0, -1.0));
	face(data, vec3(hi, 0.0, hi), vec3(hi, 0.0, lo), vec3(hi, 1.0, lo), vec3(hi, 1.0, hi),
		vec3(1.0, 0.0, 0.0));
	face(data, vec3(lo, 0.0, lo), vec3(lo, 0.0, hi), vec3(lo, 1.0, hi), vec3(lo, 1.0, lo),
		vec3(-1.0, 0.0, 0.0));
	face(data, vec3(lo, 1.0, hi), vec3(hi, 1.0, hi), vec3(hi, 1.0, lo), vec3(lo, 1.0, lo),
		vec3(0.0, 1.0, 0.0));
	return upload(data);
}

function material(): MaterialId {
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	const values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!writeUniforms(context, block.value, values).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...Material.ofKind(Program.Lit, MaterialKind.Opaque), uniforms: block.value });
	if (added.ok) { return added.value; }
	fail(`a material was refused: ${added.error.toString()}`);
	unreachable;
}

function camera(): Camera3D {
	return {
		position: vec3(0.0, 3.0, 4.0), yaw: 0.0, pitch: 0.6435011, orientation: null,
		nearPlane: 0.5, farPlane: 20.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0471976 },
	};
}

function viewOf(): CameraView {
	const view: Result<CameraView, CameraError> = camera().resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const made: MaterialId = material();
	items.push({ mesh: floor(), material: made, world: translation(0.0, 0.0, 0.0), order: 0 });
	items.push({ mesh: box(), material: made, world: translation(0.0, 0.0, 0.0), order: 0 });
	setScalableAo(forward, off ? null : { ...ScalableAoSettings.defaults(), sampleRadius: 0.5 });
	light();
}

// The ambient's rgb, then the sun: its direction and power, and its colour.
function light(): void {
	const around: float32 = stage == Stage.Around ? 0.6 : 0.0;
	const sun: float32 = stage == Stage.Around ? 0.0 : 0.6;
	for (let i = 0; i < 3; i++) {
		lights[i] = around;
		lights[8 + i] = 1.0;
	}
	lights[5] = 1.0;
	lights[7] = sun;
}

function green(point: Vec3): float32 {
	const at: Vec3 = viewOf().project(point, SCREEN, true);
	return ((voidCapturePixel(0, at.x as int32, at.y as int32) >> 16) & 255) as float32;
}

function check(): void {
	const open: float32 = green(vec3(1.8, 0.0, 2.2));
	const top: float32 = green(vec3(0.0, 1.0, 0.0));
	const foot: float32 = green(vec3(0.0, 0.0, 0.6));
	console.log(`sao: ${stage.toString()}: open floor ${open}, box top ${top}, the box's foot ${foot}`);
	if (open < 60.0) { fail(`the open floor drew ${open}, too dark to see occlusion on`); }
	if (Math.abs(top - open) > TOLERANCE) {
		fail(`the box's top drew ${top} and the open floor ${open}; neither is occluded`);
	}
	const darkens: boolean = stage == Stage.Around && !off;
	if (darkens && foot > open * 0.85) {
		fail(`the floor at the box's foot drew ${foot}, not darker than the open floor ${open}`);
	}
	if (!darkens && Math.abs(foot - open) > TOLERANCE) {
		fail(`the floor at the box's foot drew ${foot}, the open floor ${open}; nothing should darken it`);
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	setCameraView(forward.core, view);
	const drawn: Result<int32, ForwardError> = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`the frame was refused: ${drawn.error.toString()}`); }
	frames = frames + 1;
	if (frames < FRAMES) { return; }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	check();
	frames = 0;
	stage = stage == Stage.Around ? Stage.Sun : Stage.Done;
	if (stage != Stage.Done) {
		light();
		return;
	}
	console.log("PASS sao: the light around a surface darkens where the scene crowds it, the sun's does not");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
