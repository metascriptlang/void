// A floor that runs away from the camera and a wall at its far end in a forward frame with setFog: the
// floor takes each falloff's share of the fog's colour at its own distance, and the wall, whose
// material is not fogged, keeps its own. VOID_FOG_OFF=1 sets none, and the floor is one colour.
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, linearToSrgb, srgbToLinear, vec3, translation } from "../../src/math/math3d";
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
import { setCameraPosition, setFog } from "../../src/void3d/renderer";
import { DistanceFog, FogFalloff, FogFalloffKind, hazeOf } from "../../src/void3d/fog";
import { MATERIAL_SOLID, MATERIAL_UNFOGGED } from "../../src/void3d/materialBlock";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame,
} from "../../src/void3d/forwardRenderer";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

interface Stage {
	name: string;
	falloff: FogFalloff;
	share: (distance: float32) => float32;
}

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const TOLERANCE: float32 = 4.0;
const LIT: float32 = 0.6;
const HAZE: Vec3 = vec3(0.2, 0.4, 0.9);
const EYE: Vec3 = vec3(0.0, 3.0, 0.0);
const STAGES: Vec<Stage> = [
	{
		name: "linear", falloff: { kind: FogFalloffKind.Linear, start: 8.0, end: 30.0 },
		share: (d) => Math.max(0.0, Math.min(1.0, (d - 8.0) / 22.0)),
	},
	{
		name: "exponential", falloff: { kind: FogFalloffKind.Exponential, density: 0.06 },
		share: (d) => (1.0 - Math.exp(-0.06 * d)) as float32,
	},
	{
		name: "squared", falloff: { kind: FogFalloffKind.ExponentialSquared, density: 0.05 },
		share: (d) => (1.0 - Math.exp(-0.0025 * d * d)) as float32,
	},
];
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const FRAMES: int32 = 3;
const off: boolean = voidCaptureEnvInt("VOID_FOG_OFF", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + 2 * MATERIAL_UNIFORM_LENGTH,
);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let frames: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL fog: ${STAGES[stage].name}${off ? " off" : ""}: ${message}`);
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
	face(data, vec3(-40.0, 0.0, 0.0), vec3(40.0, 0.0, 0.0), vec3(40.0, 0.0, -60.0), vec3(-40.0, 0.0, -60.0),
		vec3(0.0, 1.0, 0.0));
	return upload(data);
}

function wall(): MeshId {
	let data: MeshData = MeshData.empty();
	face(data, vec3(6.0, 0.0, -40.0), vec3(16.0, 0.0, -40.0), vec3(16.0, 6.0, -40.0), vec3(6.0, 6.0, -40.0),
		vec3(0.0, 0.0, 1.0));
	return upload(data);
}

function material(flags: float32): MaterialId {
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	const values: Vec<float32> = [0.0, 0.0, flags, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!writeUniforms(context, block.value, values).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...Material.ofKind(Program.Lit, MaterialKind.Opaque), uniforms: block.value });
	if (added.ok) { return added.value; }
	fail(`a material was refused: ${added.error.toString()}`);
	unreachable;
}

function camera(): Camera3D {
	return {
		position: EYE, yaw: 0.0, pitch: 0.2, orientation: null,
		nearPlane: 0.5, farPlane: 100.0,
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
	items.push({ mesh: floor(), material: material(MATERIAL_SOLID), world: translation(0.0, 0.0, 0.0), order: 0 });
	items.push({
		mesh: wall(), material: material(MATERIAL_SOLID + MATERIAL_UNFOGGED), world: translation(0.0, 0.0, 0.0),
		order: 0,
	});
	for (let i = 0; i < 3; i++) { lights[i] = LIT; }
	fogStage();
}

function fogStage(): void {
	setFog(forward.core, off ? null : DistanceFog.hazeOf(HAZE, STAGES[stage].falloff));
}

function pixelOf(point: Vec3): Vec3 {
	const at: Vec3 = viewOf().project(point, SCREEN);
	const pixel: uint32 = voidCapturePixel(0, at.x as int32, at.y as int32) as uint32;
	return vec3(((pixel >> 24) & 255) as float32, ((pixel >> 16) & 255) as float32, ((pixel >> 8) & 255) as float32);
}

function shownThrough(haze: float32, share: float32): float32 {
	return 255.0 * linearToSrgb(srgbToLinear(LIT) * (1.0 - share) + srgbToLinear(haze) * share);
}

function expect(what: string, point: Vec3, share: float32): void {
	const drawn: Vec3 = pixelOf(point);
	const wanted: Vec3 = vec3(shownThrough(HAZE.x, share), shownThrough(HAZE.y, share), shownThrough(HAZE.z, share));
	console.log(`fog: ${STAGES[stage].name}: ${what} drew ${drawn.x} ${drawn.y} ${drawn.z}, wanted ` +
		`${wanted.x} ${wanted.y} ${wanted.z}`);
	const away: Vec3 = drawn - wanted;
	if (Math.abs(away.x) > TOLERANCE || Math.abs(away.y) > TOLERANCE || Math.abs(away.z) > TOLERANCE) {
		fail(`${what} is not the fog's share ${share} of the way to its colour`);
	}
}

function check(): void {
	for (const point of [vec3(0.0, 0.0, -6.0), vec3(6.0, 0.0, -14.0), vec3(0.0, 0.0, -40.0)]) {
		const share: float32 = off ? 0.0 : STAGES[stage].share((point - EYE).length());
		expect(`the floor at ${-point.z}`, point, share);
	}
	expect("the wall that takes no fog", vec3(11.0, 3.0, -40.0), 0.0);
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	setCameraPosition(forward.core, EYE);
	const drawn: Result<int32, ForwardError> = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`the frame was refused: ${drawn.error.toString()}`); }
	frames = frames + 1;
	if (frames < FRAMES) { return; }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	check();
	frames = 0;
	stage = stage + 1;
	if (stage < (STAGES.length as int32)) {
		fogStage();
		return;
	}
	console.log("PASS fog: the floor takes each falloff's share of the fog at its distance, an unfogged wall none");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
