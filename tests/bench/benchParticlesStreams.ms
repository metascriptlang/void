// Where the CPU target stops paying in a browser (ledger ~/metascript/.wt/traces/void-particles/sim-target.md):
// systems of N live particles stepped and written to their draw streams on each target, as an app does it, a
// frame ending in a readback. benchParticlesTarget.ms times the same question where a native build has compute.
// Prints a system's cost in milliseconds, the frame with no system taken off, the best and the median of FRAMES.

import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec4, identity, vec3 } from "../../src/math/math3d";
import { Program, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, VertexLayout } from "../../src/void3d/gpu3d";
import { Material, MaterialKind } from "../../src/void3d/material";
import { DrawContext, DrawItem, MaterialId, MeshId, addMaterial } from "../../src/void3d/draw";
import { constantColor, constantCurve, rgbaColor } from "../../src/particles/curve";
import { ParticleSystemAsset, ShapeType, SimTarget, SimulationSpace } from "../../src/particles/asset";
import { ParticleSystem, closeGpuTarget, playSystem, updateSystem } from "../../src/particles/system";
import { ParticleWriter3D, addParticleStream, writeParticleStream } from "../../src/void3d/particleWriter";
import { Camera3D, ProjectionKind } from "../../src/void3d/camera";
import { ForwardRenderer, renderFrame } from "../../src/void3d/forwardRenderer";
import { voidCaptureBackend, voidCaptureExit, voidCaptureGrab } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const STEP: float64 = 1.0 / 60.0;
const WARM: int32 = 66;
const FRAMES: int32 = 15;
const COUNTS: int32[5] = [256, 1024, 4096, 16384, 65536];

struct Arm {
	target: SimTarget;
	count: int32;
	turbulent: boolean;
	systems: int32;
}

let context: DrawContext = DrawContext.withUniformCapacity(2048);
let forward: ForwardRenderer | null = null;
let material: MaterialId | null = null;
let writer: ParticleWriter3D = ParticleWriter3D.create();
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let arms: Vec<Arm> = [];
let at: int32 = 0;
let frames: int32 = 0;
let systems: Vec<ParticleSystem> = [];
let streams: Vec<MeshId> = [];
let times: Vec<float64> = [];
let empty: float64 = 0.0;

function stop(message: string): void {
	console.log(`FAIL particle streams: ${message}`);
	voidCaptureExit(1);
}

function assetOf(arm: Arm): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.simTarget = arm.target;
	a.main.maxParticles = arm.count + arm.count / 8;
	a.main.startLifetime = constantCurve(1.0);
	a.main.startSpeed = constantCurve(1.0);
	a.main.startSizeX = constantCurve(0.01);
	a.main.startColor = constantColor(rgbaColor(1.0, 0.6, 0.2, 1.0));
	a.main.gravityModifier = constantCurve(0.2);
	a.main.simulationSpace = SimulationSpace.World;
	a.emission.rateOverTime = constantCurve(arm.count as float32);
	a.shape.shapeType = ShapeType.Sphere;
	a.shape.radius = 0.5;
	a.turbulence.enabled = arm.turbulent;
	a.turbulence.influence = constantCurve(0.2);
	return a;
}

function open(arm: Arm): void {
	for (const sys of systems) {
		let done = sys;
		closeGpuTarget(done);
	}
	systems = [];
	streams = [];
	for (let i = 0; i < arm.systems; i++) {
		const made = ParticleSystem.create(assetOf(arm), (i + 1) as uint32);
		if (!made.ok) { stop(`create refused ${made.error}`); unreachable; }
		let sys = made.value;
		sys.clock.fixedStep = STEP;
		const stream = addParticleStream(context, sys, VertexLayout.Particle);
		if (!stream.ok) { stop(`a stream was refused ${stream.error}`); unreachable; }
		playSystem(sys, identity());
		systems.push(sys);
		streams.push(stream.value);
	}
	frames = 0;
	times = [];
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const made = ForwardRenderer.create(context, GREY);
	const dot = addMaterial(context, Material.ofKind(Program.Particle, MaterialKind.Opaque));
	if (!made.ok) { stop(`the renderer was refused: ${made.error.toString()}`); unreachable; }
	if (!dot.ok) { stop(`the material was refused: ${dot.error.toString()}`); unreachable; }
	forward = made.value;
	material = dot.value;
	arms.push({ target: SimTarget.Cpu, count: 256, turbulent: false, systems: 0 });
	for (const turbulent of [true, false]) {
		for (const count of COUNTS) {
			for (const target of [SimTarget.Cpu, SimTarget.Gpu]) {
				arms.push({ target, count, turbulent, systems: count <= 1024 ? 16 : count <= 4096 ? 8 : 2 });
			}
		}
	}
	open(arms[0]);
}

function report(arm: Arm): void {
	times.sort((a, b) => a - b);
	const best = times[0];
	const median = times[(times.length as int32) / 2];
	if (arm.systems == 0) {
		empty = median;
		console.log(`particle streams: an empty frame ${best.toFixed(2)} to ${median.toFixed(2)} ms`);
		return;
	}
	const each = arm.systems as float64;
	console.log(
		`particle streams ${arm.turbulent ? "turbulent" : "plain"} ${arm.count} ${arm.target == SimTarget.Cpu ? "cpu" : "gpu"}: ` +
		`${((best - empty) / each).toFixed(3)} best ${((median - empty) / each).toFixed(3)} median, ${systems[0].simTarget}`,
	);
}

function frame(): void {
	const fwd: ForwardRenderer | null = forward;
	const dots: MaterialId | null = material;
	if (fwd === null || dots === null) { unreachable; }
	const started: float64 = performance.now();
	let items: Vec<DrawItem> = [];
	for (let i = 0; i < systems.length; i++) {
		let sys = systems[i];
		if (!updateSystem(sys, STEP, identity()).ok) { stop("update refused"); }
		const drawn = writeParticleStream(context, streams[i], writer, sys, vec3(0.0, 0.0, 4.0), vec3(0.0, 0.0, -1.0));
		if (!drawn.ok) { stop(`write refused ${drawn.error}`); }
		systems[i] = sys;
		items.push({ mesh: streams[i], material: dots, world: identity() });
	}
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 10.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.02, snap: false },
	};
	const view = camera.resolve(fbWidth(), fbHeight());
	if (!view.ok) { stop("the camera was refused"); unreachable; }
	view.value.writeCameraBlock(cameraValues);
	const done = renderFrame(fwd, items, cameraValues, lights, fbWidth(), fbHeight());
	if (!done.ok) { stop(`the frame was refused: ${done.error.toString()}`); }
	if (voidCaptureGrab(0) == 0) { stop("the readback failed"); }
	frames++;
	if (frames > WARM) { times.push(performance.now() - started); }
	if (frames < WARM + FRAMES) { return; }
	report(arms[at]);
	at++;
	if (at < arms.length) { open(arms[at]); return; }
	console.log("PASS particle streams: every arm timed");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
