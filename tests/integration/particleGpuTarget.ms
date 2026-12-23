// A system on the GPU drawn through the forward renderer beside the same system forced onto the
// CPU, both through addParticleStream and writeParticleStream: the app code is the same, the target
// is chosen once by create (src/particles/simTarget.ms), and both show their particles. A second pair
// draws one bar a system, turned a quarter over its life and showing its sheet's second frame. Auto puts
// the first on the GPU where AUTO_GPU_BACKEND holds; elsewhere it is forced there, so a backend can
// pass this before Auto takes it.

import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec4, vec3, translation } from "../../src/math/math3d";
import { Material, MaterialKind } from "../../src/void3d/material";
import {
	Program, VertexLayout, BILLBOARD_UNIFORM_LENGTH, BILLBOARD_UNIFORM_SLOT, LIGHT_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, addMaterial, addTexture, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { FilterMode, Wrap } from "../../src/gpu/state";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { ParticleSystemAsset, ShapeType, SimTarget, SimulationSpace } from "../../src/particles/asset";
import { constantCurve, constantColor, rgbaColor } from "../../src/particles/curve";
import { AUTO_GPU_BACKEND, GPU_SIM_MIN_CAPACITY } from "../../src/particles/simTarget";
import { ParticleSystem, playSystem, updateSystem } from "../../src/particles/system";
import {
	ParticleWriter3D, addParticleStream, writeParticleStream,
} from "../../src/void3d/particleWriter";
import { LowResView } from "../../src/void3d/blit";
import { ForwardRenderer, ForwardError, renderFrame } from "../../src/void3d/forwardRenderer";
import { voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureExit } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const GPU_ASKED: SimTarget = AUTO_GPU_BACKEND ? SimTarget.Auto : SimTarget.Gpu;
const ASKED: string = AUTO_GPU_BACKEND ? "Auto" : "a forced Gpu";
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const FRAMES: int32 = 40;
const STEP: float64 = 1.0 / 60.0;

let context: DrawContext = DrawContext.withUniformCapacity(1024);
let forward: ForwardRenderer | null = null;
let systems: Vec<ParticleSystem> = [];
let streams: Vec<MeshId> = [];
let items: Vec<DrawItem> = [];
let writer: ParticleWriter3D = ParticleWriter3D.create();
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let frameCount: int32 = 0;
const XS: Vec<float32> = [-1.5, 1.5, -1.5, 1.5];
const YS: Vec<float32> = [0.0, 0.0, -1.4, -1.4];

function fail(message: string): void {
	console.log(`FAIL particle gpu target: ${message}`);
	voidCaptureExit(1);
}

// A torch with nothing the GPU blocks lack.
function torch(target: SimTarget): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.simTarget = target;
	a.main.maxParticles = GPU_SIM_MIN_CAPACITY * 2;
	a.main.startLifetime = constantCurve(1.0);
	a.main.startSpeed = constantCurve(0.4);
	a.main.startSizeX = constantCurve(0.2);
	a.main.startColor = constantColor({ r: 1.0, g: 0.0, b: 0.0, a: 1.0 });
	a.main.gravityModifier = constantCurve(0.0);
	a.main.simulationSpace = SimulationSpace.Local;
	a.emission.rateOverTime = constantCurve(400.0);
	a.shape.shapeType = ShapeType.Sphere;
	a.shape.radius = 0.0;
	a.turbulence.enabled = true;
	a.turbulence.noiseStrength = 1.0;
	a.turbulence.influence = constantCurve(0.3);
	return a;
}

// One bar 1.2 by 0.3 that stands upright at the last frame, on the second of two frames.
function bar(target: SimTarget): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.simTarget = target;
	a.main.maxParticles = GPU_SIM_MIN_CAPACITY * 2;
	a.main.startLifetime = constantCurve(10.0);
	a.main.startSpeed = constantCurve(0.0);
	a.main.startSize3D = true;
	a.main.startSizeX = constantCurve(1.2);
	a.main.startSizeY = constantCurve(0.3);
	a.main.startColor = constantColor(rgbaColor(1.0, 1.0, 1.0, 1.0));
	a.emission.rateOverTime = constantCurve(0.0);
	a.emission.bursts = [{ time: 0.0, count: constantCurve(1.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
	a.shape.enabled = false;
	a.rotationOverLifetime.enabled = true;
	a.rotationOverLifetime.z = constantCurve((Math.PI * 0.5 / ((FRAMES as float64) * STEP)) as float32);
	a.textureSheetAnimation.enabled = true;
	a.textureSheetAnimation.numTilesX = 2;
	a.textureSheetAnimation.numTilesY = 1;
	a.textureSheetAnimation.frameOverTime = constantCurve(0.75);
	return a;
}

function barMaterial(): MaterialId {
	const texels: uint32[] = [0xFF0000FF, 0xFF00FF00];
	const atlas = addTexture(context, { pixels: texels, width: 2, height: 1, filter: FilterMode.Nearest, wrap: Wrap.Clamp });
	if (!atlas.ok) { fail("atlas refused"); unreachable; }
	const block = reserveUniforms(context, BILLBOARD_UNIFORM_SLOT, BILLBOARD_UNIFORM_LENGTH);
	if (!block.ok) { fail("billboard block refused"); unreachable; }
	const uniforms: Vec<float32> = [1, 1, 1, 1, 2, 0, 0.25, 0];
	if (!writeUniforms(context, block.value, uniforms).ok) { fail("uniform write refused"); }
	const made = addMaterial(context, {
		...Material.ofKind(Program.ParticleVisual, MaterialKind.Alpha), texture: atlas.value, uniforms: block.value,
	});
	if (!made.ok) { fail("visual material refused"); unreachable; }
	return made.value;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (!made.ok) { fail("forward preset refused"); }
	if (made.ok) { forward = made.value; }
	const material: Result<MaterialId, MaterialError> =
		addMaterial(context, Material.ofKind(Program.Particle, MaterialKind.Opaque));
	if (!material.ok) { fail("material refused"); return; }
	const bars = barMaterial();
	for (let i = 0; i < 4; i++) {
		const target = i % 2 == 0 ? GPU_ASKED : SimTarget.Cpu;
		const created = ParticleSystem.create(i < 2 ? torch(target) : bar(target), 5);
		if (!created.ok) { fail(`create refused: ${created.error}`); return; }
		let sys = created.value;
		sys.clock.fixedStep = STEP;
		sys.gravity = vec3(0.0, 0.0, 0.0);
		const stream = addParticleStream(context, sys, i < 2 ? VertexLayout.Particle : VertexLayout.ParticleVisual);
		if (!stream.ok) { fail("stream refused"); return; }
		const world = translation(XS[i], YS[i], 0.0);
		playSystem(sys, world);
		streams.push(stream.value);
		items.push({ mesh: stream.value, material: i < 2 ? material.value : bars, world: translation(0.0, 0.0, 0.0) });
		systems.push(sys);
	}
	if (systems[2].simTarget != SimTarget.Gpu) { fail(`${ASKED} did not put a turning, sheeted system on the GPU`); }
	if (systems[0].simTarget != SimTarget.Gpu) { fail(`${ASKED} did not put a covered system of 512 on the GPU`); }
	if (systems[1].simTarget != SimTarget.Cpu) { fail("Cpu was not obeyed"); }
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0,
		nearPlane: 0.1, farPlane: 10.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.02, snap: false },
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

// Byte `shift` (24 red, 16 green) of the pixel over world (x, y).
function byteAt(view: CameraView, x: float32, y: float32, shift: int64): int32 {
	const point = view.project(vec3(x, y, 0.0), SCREEN, true);
	const pixel: int64 = voidCapturePixel(0, point.x as int32, point.y as int32);
	if (pixel < 0) { fail("readback pixel missing"); }
	return ((pixel >> shift) & 255) as int32;
}

function red(view: CameraView, x: float32, y: float32): int32 {
	return byteAt(view, x, y, 24);
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("framebuffer size changed"); }
	for (let i = 0; i < (systems.length as int32); i++) {
		let sys = systems[i];
		const world = translation(XS[i], YS[i], 0.0);
		if (!updateSystem(sys, STEP, world).ok) { fail("update refused"); }
		const drawn = writeParticleStream(context, streams[i], writer, sys, vec3(0.0, 0.0, 4.0), vec3(0.0, 0.0, -1.0));
		if (!drawn.ok) { fail(`write refused: ${drawn.error}`); }
		systems[i] = sys;
	}
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	const fwd: ForwardRenderer | null = forward;
	if (fwd !== null) {
		const done: Result<int32, ForwardError> = renderFrame(fwd, items, cameraValues, lights, WIDTH, HEIGHT);
		if (!done.ok) { fail(`forward refused: ${done.error.toString()}`); }
	}
	frameCount = frameCount + 1;
	if (frameCount < FRAMES) { return; }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	const gpuAt: int32 = red(view, XS[0], 0.0);
	const cpuAt: int32 = red(view, XS[1], 0.0);
	const empty: int32 = red(view, 0.0, 2.0);
	console.log(`particle gpu target: red at the GPU emitter ${gpuAt}, at the CPU emitter ${cpuAt}, empty ${empty}`);
	if (gpuAt < 200) { fail("the GPU target's particles are not drawn at its emitter"); }
	if (cpuAt < 200) { fail("the CPU target's particles are not drawn at its emitter"); }
	if (empty > 80) { fail("particles drawn far from both emitters"); }
	for (let i = 2; i < 4; i++) {
		const upright = byteAt(view, XS[i], YS[i] + 0.45, 16);
		const wrongFrame = red(view, XS[i], YS[i] + 0.45);
		const beside = byteAt(view, XS[i] + 0.45, YS[i], 16);
		console.log(`particle gpu target: bar ${i}: green above ${upright}, red above ${wrongFrame}, green beside ${beside}`);
		if (upright < 200) { fail(`bar ${i} is not turned upright`); }
		if (wrongFrame > 80) { fail(`bar ${i} does not show the sheet's second frame`); }
		if (beside > 80) { fail(`bar ${i} still lies across`); }
	}
	console.log(`PASS particle gpu target: ${ASKED} chose the GPU, both targets drawn through one stream helper`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
