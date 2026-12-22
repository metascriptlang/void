// A system on the GPU drawn through the forward renderer beside the same system forced onto the
// CPU, both through addParticleStream and writeParticleStream: the app code is the same, the target
// is chosen once by create (src/particles/simTarget.ms), and both show their particles. Auto puts
// the first on the GPU where AUTO_GPU_BACKEND holds; elsewhere it is forced there, so a backend can
// pass this before Auto takes it.

import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec4, vec3, translation } from "../../src/math/math3d";
import { Material, MaterialKind } from "../../src/void3d/material";
import { Program, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH } from "../../src/void3d/gpu3d";
import { DrawContext, DrawItem, MeshId, MaterialId, MaterialError, addMaterial } from "../../src/void3d/draw";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { ParticleSystemAsset, ShapeType, SimTarget, SimulationSpace } from "../../src/particles/asset";
import { constantCurve, constantColor } from "../../src/particles/curve";
import { AUTO_GPU_BACKEND } from "../../src/particles/simTarget";
import { ParticleSystem, playSystem, updateSystem } from "../../src/particles/system";
import { ParticleWriter3D, addParticleStream, writeParticleStream } from "../../src/void3d/particleWriter";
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
const XS: Vec<float32> = [-1.5, 1.5];

function fail(message: string): void {
	console.log(`FAIL particle gpu target: ${message}`);
	voidCaptureExit(1);
}

// A torch with nothing the GPU blocks lack, 512 slots: above GPU_SIM_MIN_CAPACITY.
function torch(target: SimTarget): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.simTarget = target;
	a.main.maxParticles = 512;
	a.main.startLifetime = constantCurve(1.0);
	a.main.startSpeed = constantCurve(0.4);
	a.main.startSizeX = constantCurve(0.2);
	a.main.startColor = constantColor({ r: 1.0, g: 0.0, b: 0.0, a: 1.0 });
	a.main.gravityModifier = constantCurve(0.0);
	a.main.simulationSpace = SimulationSpace.World;
	a.emission.rateOverTime = constantCurve(400.0);
	a.shape.shapeType = ShapeType.Sphere;
	a.shape.radius = 0.0;
	a.turbulence.enabled = true;
	a.turbulence.noiseStrength = 1.0;
	a.turbulence.influence = constantCurve(0.3);
	return a;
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
	for (const target of [GPU_ASKED, SimTarget.Cpu]) {
		const created = ParticleSystem.create(torch(target), 5);
		if (!created.ok) { fail(`create refused: ${created.error}`); return; }
		let sys = created.value;
		sys.clock.fixedStep = STEP;
		sys.gravity = vec3(0.0, 0.0, 0.0);
		const stream = addParticleStream(context, sys);
		if (!stream.ok) { fail("stream refused"); return; }
		const world = translation(XS[systems.length as int32], 0.0, 0.0);
		playSystem(sys, world);
		streams.push(stream.value);
		items.push({ mesh: stream.value, material: material.value, world: translation(0.0, 0.0, 0.0) });
		systems.push(sys);
	}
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

// The red byte of the pixel over world (x, y).
function red(view: CameraView, x: float32, y: float32): int32 {
	const point = view.project(vec3(x, y, 0.0), SCREEN, true);
	const pixel: int64 = voidCapturePixel(0, point.x as int32, point.y as int32);
	if (pixel < 0) { fail("readback pixel missing"); }
	return ((pixel >> 24) & 255) as int32;
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("framebuffer size changed"); }
	let scratch: Vec<float32> = new Array(512 * 8);
	for (let i = 0; i < (systems.length as int32); i++) {
		let sys = systems[i];
		const world = translation(XS[i], 0.0, 0.0);
		if (!updateSystem(sys, STEP, world).ok) { fail("update refused"); }
		const drawn = writeParticleStream(context, streams[i], writer, sys, vec3(0.0, 0.0, 4.0), vec3(0.0, 0.0, -1.0), scratch);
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
	console.log(`PASS particle gpu target: ${ASKED} chose the GPU, both targets drawn through one stream helper`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
