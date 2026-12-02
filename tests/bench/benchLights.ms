// Void's counterpart of Bevy's many_lights stress test (docs/VOID3D.md "Bevy comparison bench",
// row 6): 100k point lights of range 0.3 on a sphere of radius 50 (Fibonacci spiral, random hue),
// an inverted white sphere of radius 50 around them, one pink cube of side 5 at (0, 50, 0), the
// camera at the origin turning about Z then X by 0.15 rad per second of real frame time, a
// 1920x1080 window at scale factor 1, and frame_time lines in the format of Bevy's
// LogDiagnosticsPlugin (scripts/frameTime.sh). BENCH_LIGHTS_COUNT is the light count,
// BENCH_LIGHTS_SECONDS how many lines to print before exiting, BENCH_LIGHTS_SAMPLES the MSAA
// count (4 by default as Bevy; the macOS window driver takes only 1). BENCH_LIGHTS_PHASES=1 also
// prints one `lights.window` line a second (lights in the view's clusters) and, at exit, the
// median CPU time of refresh, collectLights and renderFrame's steps as benchCubes does.
// BENCH_LIGHTS_GPU=1 reads the GPU time of each pass through the door's timer and prints the
// medians as `lights.gpu` lines at exit.

import { env, exit } from "std/process";
import { FrameTimeLog, positiveEnv, startFrameTimeLog, tick, lastFrameSeconds } from "./frameTimeLog";
import { cubesCamera, placed } from "./cubesLayout";
import { Mat4, Vec3, vec3, identity, identityQuat, rotationX, rotationZ, Vec4 } from "../../src/math/math3d";
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import {
	DOOR_STAT_DRAWS, DOOR_STAT_PIPELINE_CHANGES, DOOR_STAT_BUFFER_BYTES, DOOR_STAT_UNIFORM_APPLIES,
	DOOR_STAT_UNIFORM_RING_BYTES, doorFrameStat, doorEnableGpuTimer, doorGpuTimerFrame,
	doorGpuTimerPassCount, doorGpuTimerPassMs, doorGpuTimerPassLabel,
} from "../../src/gpu/doorGpu.ms";
import { GPU_TIMER_ON } from "../../src/gpu/gpuTimer.ms";
import { PresentMode, setPresentMode } from "../../src/host/window";
import { RenderState } from "../../src/gpu/state";
import {
	MeshData, MeshError, Rgba, addQuad, addGeoSphere,
} from "../../src/void3d/meshData";
import { Material, Phase, UniformBlock, pbrBlock } from "../../src/void3d/material";
import { PbrResponseError } from "../../src/void3d/pbrResponse";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import { CameraView } from "../../src/void3d/camera";
import { setCameraPosition, setCameraView } from "../../src/void3d/renderer";
import { ClusterAssignment, ClusterError, assignLights } from "../../src/void3d/clusters";
import {
	Scene3D, NodeId3D, SceneError, Transform3D, LightInstance, LightKind, LightError,
	addMeshNode, addLightNode, refresh, collectLights, setAmbient,
} from "../../src/void3d/scene";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame, prepareFrame, drawToScreen,
} from "../../src/void3d/forwardRenderer";
import { endPass, commit } from "../../src/gpu/door";
import {
	STEP_COUNT, timeFrameSteps, clearFrameSteps, stepSpent,
} from "../../src/void3d/frameSteps";
import { beginScreenPass } from "../../src/gpu/target";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// many_lights.rs: a 1920x1080 window at scale factor 1, Bevy's default 4x MSAA.
const WIDTH: int32 = 1920;
const HEIGHT: int32 = 1080;
const SAMPLES: int32 = positiveEnv("BENCH_LIGHTS_SAMPLES", 4);
const LIGHT_COUNT: int32 = positiveEnv("BENCH_LIGHTS_COUNT", 100000);
const LIGHT_RANGE: float32 = 0.3;
const SPHERE_RADIUS: float32 = 50.0;
// Bevy's PointLight.intensity of 1000 lm is 1000 / 4 pi cd, and the default camera exposure
// 2^-9.7 / 1.2 (EV100_BLENDER) scales it, as it scales AmbientLight's default brightness of 80.
const EXPOSURE: float64 = Math.pow(2.0, -9.7) / 1.2;
const LIGHT_POWER: float32 = (1000.0 / (4.0 * Math.PI) * EXPOSURE) as float32;
const AMBIENT: float32 = (80.0 * EXPOSURE) as float32;
// many_lights.rs move_camera: rotate_z then rotate_x by 0.15 rad per second of frame time.
const TURN_PER_SECOND: float64 = 0.15;
const SCREEN_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

let context: DrawContext =
	DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH + PBR_MATERIAL_UNIFORM_LENGTH);
let forward: ForwardRenderer = makeForward();
let scene: Scene3D = Scene3D.create(context);
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let cameraRotation: Mat4 = identity();
const CAMERA_POSITION: Vec3 = vec3(0.0, 0.0, 0.0);
let frameLog: FrameTimeLog = startFrameTimeLog(1);
const PHASES: boolean = env.get("BENCH_LIGHTS_PHASES") == "1";
let refreshMs: Vec<float64> = [];
let lightsMs: Vec<float64> = [];
let prepareMs: Vec<float64> = [];
let drawMs: Vec<float64> = [];
let commitMs: Vec<float64> = [];
let stepMs: Vec<Vec<float64>> = [];
let otherMs: Vec<float64> = [];
const GPU: boolean = env.get("BENCH_LIGHTS_GPU") == "1";
const GPU_PASSES: int32 = 16;
let gpuFrame: int64 = -1;
let gpuLabels: Vec<string> = [];
let gpuPassMs: Vec<Vec<float64>> = [];
let gpuTotalMs: Vec<float64> = [];
let windowStart: int32 = 0;
let seed: uint32 = 0x9e3779b9;
const STEP_NAMES: Vec<string> = [
	"pickMeshLods", "checkItems", "frameBlocks", "collectVisible", "sortByMaterial",
	"sortOthers", "stageCut", "stageRows", "appendRows", "drawLoop",
];

function median(ref samples: Vec<float64>): float64 {
	samples.sortBy((a: float64, b: float64): number => a - b);
	return samples[(samples.length as int32) / 2];
}

function windowMedian(samples: Readonly<Span<float64>>, from: int32): float64 {
	let window: Vec<float64> = [];
	for (let i = from; i < (samples.length as int32); i++) { window.push(samples[i]); }
	if (window.length == 0) { return 0.0; }
	return median(window);
}

// The lights some cluster of the current view lists, which is what Bevy's "Visible Lights" counts
// once its frustum and cluster culling have run: the camera has turned since, so a light's
// presence is read by assigning the frame's records to this frame's clusters again.
function lightsInClusters(): int32 {
	const assigned: Result<ClusterAssignment, ClusterError> = assignLights(
		forward.core.clusters.config, cameraView(), fbWidth(), fbHeight(),
		forward.core.clusters.farthestZ, forward.core.clusters.clusterLights,
	);
	if (!assigned.ok) {
		console.log(`benchLights: the clusters were refused, ${assigned.error.toString()}`);
		unreachable;
	}
	let seen: Vec<boolean> = new Array(LIGHT_COUNT);
	for (let i = 0; i < LIGHT_COUNT; i++) { seen[i] = false; }
	let found: int32 = 0;
	for (const light of assigned.value.lightIndices) {
		if (!seen[light]) { seen[light] = true; found = found + 1; }
	}
	return found;
}

function printWindow(): void {
	let line: string = `lights.window ${frameLog.lines} frames ${(prepareMs.length as int32) - windowStart} ` +
		`lights ${LIGHT_COUNT} inClusters ${lightsInClusters()} ` +
		`prepareFrame ${windowMedian(prepareMs, windowStart)}`;
	for (let step = 0; step < STEP_COUNT; step++) {
		line = line + ` ${STEP_NAMES[step]} ${windowMedian(stepMs[step], windowStart)}`;
	}
	line = line + ` refresh ${windowMedian(refreshMs, windowStart)} collectLights ${windowMedian(lightsMs, windowStart)}`;
	console.log(line);
	windowStart = prepareMs.length as int32;
}

function readGpuTimer(): void {
	if (doorGpuTimerFrame() < 0 || doorGpuTimerFrame() == gpuFrame) { return; }
	gpuFrame = doorGpuTimerFrame();
	let total: float64 = 0.0;
	const count: int32 = doorGpuTimerPassCount();
	for (let i = 0; i < count; i++) {
		if (i == (gpuLabels.length as int32)) {
			gpuLabels.push(doorGpuTimerPassLabel(i));
			gpuPassMs.push([]);
		}
		gpuPassMs[i].push(doorGpuTimerPassMs(i));
		total = total + doorGpuTimerPassMs(i);
	}
	gpuTotalMs.push(total);
}

function printGpu(): void {
	if (gpuTotalMs.length == 0) { console.log("lights.gpu no frame was read"); return; }
	console.log(`lights.gpu frames ${gpuTotalMs.length} total ${median(gpuTotalMs)} ms`);
	for (let i = 0; i < (gpuLabels.length as int32); i++) {
		let own: Vec<float64> = gpuPassMs[i];
		console.log(`lights.gpu pass ${i} ${gpuLabels[i]} ${median(own)} ms`);
	}
}

function printPhases(): void {
	console.log(`lights.framebuffer ${fbWidth()}x${fbHeight()} requested ${WIDTH}x${HEIGHT}`);
	console.log(`lights.phase refresh ${median(refreshMs)} ms`);
	console.log(`lights.phase collectLights ${median(lightsMs)} ms`);
	console.log(`lights.phase prepareFrame ${median(prepareMs)} ms`);
	console.log(`lights.phase drawToScreen ${median(drawMs)} ms`);
	console.log(`lights.phase commit ${median(commitMs)} ms`);
	for (let step = 0; step < STEP_COUNT; step++) {
		console.log(`lights.step ${STEP_NAMES[step]} ${windowMedian(stepMs[step], 0)} ms`);
	}
	console.log(`lights.step other ${median(otherMs)} ms`);
	console.log(
		`lights.door draws ${doorFrameStat(DOOR_STAT_DRAWS)} pipelineChanges ` +
		`${doorFrameStat(DOOR_STAT_PIPELINE_CHANGES)} bufferBytes ${doorFrameStat(DOOR_STAT_BUFFER_BYTES)} ` +
		`uniformApplies ${doorFrameStat(DOOR_STAT_UNIFORM_APPLIES)} uniformRingBytes ` +
		`${doorFrameStat(DOOR_STAT_UNIFORM_RING_BYTES)}`,
	);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(context, { x: 0.0, y: 0.0, z: 0.0, w: 1.0 });
	if (made.ok) { return made.value; }
	unreachable;
}

// thread_rng's stand-in: xorshift32 from a fixed seed, so every run lights the same hues.
function nextUnit(): float64 {
	seed = seed ^ (seed << 13);
	seed = seed ^ (seed >> 17);
	seed = seed ^ (seed << 5);
	return (seed as float64) / 4294967296.0;
}

function srgbToLinear(value: float64): float32 {
	if (value <= 0.04045) { return (value / 12.92) as float32; }
	return Math.pow((value + 0.055) / 1.055, 2.4) as float32;
}

// Color::hsl(hue, 1.0, 0.5) as the light's linear colour: Hsla to Srgba to LinearRgba.
function hslLight(hue: float64): Vec3 {
	const sector: float64 = hue / 60.0;
	const x: float64 = 1.0 - Math.abs(sector % 2.0 - 1.0);
	let red: float64 = 0.0;
	let green: float64 = 0.0;
	let blue: float64 = 0.0;
	if (sector < 1.0) { red = 1.0; green = x; }
	else if (sector < 2.0) { red = x; green = 1.0; }
	else if (sector < 3.0) { green = 1.0; blue = x; }
	else if (sector < 4.0) { green = x; blue = 1.0; }
	else if (sector < 5.0) { red = x; blue = 1.0; }
	else { red = 1.0; blue = x; }
	return vec3(srgbToLinear(red), srgbToLinear(green), srgbToLinear(blue));
}

// Bevy's Cuboid: six faces of four vertices, each with its own normal, 24 vertices, 36 indices.
function cuboid(half: float32, color: Rgba): MeshId {
	let data: MeshData = MeshData.empty();
	const faces: Vec<Vec3> = [
		vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, -1.0), vec3(0.0, 1.0, 0.0),
		vec3(-1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0),
		vec3(0.0, 1.0, 0.0), vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, -1.0),
		vec3(0.0, -1.0, 0.0), vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0),
		vec3(0.0, 0.0, 1.0), vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0),
		vec3(0.0, 0.0, -1.0), vec3(-1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0),
	];
	for (let f = 0; f < 6; f++) {
		const n: Vec3 = faces[f * 3];
		const c: Vec3 = n.scaled(half);
		const du: Vec3 = faces[f * 3 + 1].scaled(half);
		const dv: Vec3 = faces[f * 3 + 2].scaled(half);
		const built: Result<int32, MeshError> = addQuad(
			data, c - du - dv, c + du - dv, c + du + dv, c - du + dv, n, color,
		);
		if (!built.ok) { unreachable; }
	}
	return upload(data);
}

// Sphere::new(50).mesh().ico(9) is 2000 triangles; the geosphere's nearest count is level 4, 2048.
function sphereMesh(): MeshId {
	let data: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addGeoSphere(data, SPHERE_RADIUS, WHITE, 4);
	if (!built.ok) { unreachable; }
	return upload(data);
}

function upload(data: MeshData): MeshId {
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

// StandardMaterial: metallic 0, perceptual roughness 0.5; the base colour is the vertex colour.
function standardMaterial(): MaterialId {
	const key: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const values: Result<Vec<float32>, PbrResponseError> =
		pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 });
	if (!values.ok) { unreachable; }
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values.value).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		uniforms: reserved.value,
	});
	if (added.ok) { return added.value; }
	unreachable;
}

function addMesh(mesh: MeshId, material: MaterialId, local: Transform3D): void {
	const added: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), local, mesh, material);
	if (!added.ok) {
		console.log(`benchLights: a mesh was refused, ${added.error.toString()}`);
		unreachable;
	}
}

// many_lights.rs fibonacci_spiral_on_sphere and spherical_polar_to_cartesian, in f64.
function lightPosition(i: int32): Vec3 {
	const golden: float64 = 0.5 * (1.0 + Math.sqrt(5.0));
	const epsilon: float64 = 0.36;
	const at: float64 = i as float64;
	const theta: float64 = Math.PI * 2.0 * (at / golden);
	const phi: float64 = Math.acos(
		1.0 - 2.0 * (at + epsilon) / ((LIGHT_COUNT as float64) - 1.0 + 2.0 * epsilon),
	);
	const radius: float64 = SPHERE_RADIUS as float64;
	return vec3(
		(radius * Math.cos(theta) * Math.sin(phi)) as float32,
		(radius * Math.sin(theta) * Math.sin(phi)) as float32,
		(radius * Math.cos(phi)) as float32,
	);
}

function init(): void {
	gfxSetup();
	if (GPU && doorEnableGpuTimer(GPU_PASSES) != GPU_TIMER_ON) {
		console.log("benchLights: this device has no timestamp-query");
		unreachable;
	}
	const material: MaterialId = standardMaterial();
	addMesh(sphereMesh(), material, placed(vec3(0.0, 0.0, 0.0), identityQuat(), -1.0));
	// StandardMaterial base_color DEEP_PINK, srgb (255, 20, 147).
	const pink: Rgba = {
		red: srgbToLinear(1.0), green: srgbToLinear(20.0 / 255.0), blue: srgbToLinear(147.0 / 255.0),
		alpha: 1.0,
	};
	addMesh(cuboid(0.5, pink), material, placed(vec3(0.0, SPHERE_RADIUS, 0.0), identityQuat(), 5.0));
	for (let i = 0; i < LIGHT_COUNT; i++) {
		const light: LightInstance = {
			kind: LightKind.Point, color: hslLight(nextUnit() * 360.0),
			radius: LIGHT_RANGE, power: LIGHT_POWER, priority: 0,
		};
		const _added: NodeId3D =
			addLightNode(scene, scene.rootId(), placed(lightPosition(i), identityQuat(), 1.0), light);
	}
	setAmbient(scene, vec3(AMBIENT, AMBIENT, AMBIENT));
	console.log(`lights.count ${LIGHT_COUNT}`);
	if (PHASES) {
		timeFrameSteps(true);
		for (let step = 0; step < STEP_COUNT; step++) { stepMs.push([]); }
	}
	frameLog = startFrameTimeLog(positiveEnv("BENCH_LIGHTS_SECONDS", 30));
}

function cameraView(): CameraView {
	return cubesCamera(cameraRotation, CAMERA_POSITION, fbWidth(), fbHeight());
}

function frame(): void {
	const linesBefore: int32 = frameLog.lines;
	const done: boolean = tick(frameLog, performance.now());
	if (PHASES && frameLog.lines != linesBefore) { printWindow(); }
	if (GPU) { readGpuTimer(); }
	if (done) {
		console.log(`lights.frames ${frameLog.frames}`);
		if (GPU) { printGpu(); }
		if (PHASES) { printPhases(); }
		exit(0);
	}
	const step: float32 = (lastFrameSeconds(frameLog) * TURN_PER_SECOND) as float32;
	cameraRotation = cameraRotation * rotationZ(step) * rotationX(step);
	const view: CameraView = cameraView();
	const t0: float64 = performance.now();
	const _drawn: int32 = refresh(scene, items);
	const t1: float64 = performance.now();
	const lit: Result<int32, LightError> = collectLights(scene, lights, view);
	const t2: float64 = performance.now();
	if (!lit.ok) {
		console.log(`benchLights: a light was refused, ${lit.error.toString()}`);
		unreachable;
	}
	setCameraPosition(forward.core, CAMERA_POSITION);
	setCameraView(forward.core, view);
	view.writeCameraBlock(cameraValues);
	if (PHASES) {
		phasedFrame(t0, t1, t2);
		return;
	}
	const drawn: Result<int32, ForwardError> =
		renderFrame(forward, items, cameraValues, lights, fbWidth(), fbHeight(), scene.itemCulls);
	if (!drawn.ok) {
		console.log(`benchLights: the frame was refused, ${drawn.error.toString()}`);
		unreachable;
	}
}

function phasedFrame(t0: float64, t1: float64, t2: float64): void {
	clearFrameSteps();
	const t3: float64 = performance.now();
	const prepared: Result<int32, ForwardError> =
		prepareFrame(forward, items, cameraValues, lights, fbWidth(), fbHeight(), scene.itemCulls);
	if (!prepared.ok) {
		console.log(`benchLights: the frame was refused, ${prepared.error.toString()}`);
		unreachable;
	}
	const t4: float64 = performance.now();
	beginScreenPass(SCREEN_CLEAR);
	drawToScreen(forward);
	endPass();
	const t5: float64 = performance.now();
	commit();
	const t6: float64 = performance.now();
	refreshMs.push(t1 - t0);
	lightsMs.push(t2 - t1);
	prepareMs.push(t4 - t3);
	drawMs.push(t5 - t4);
	commitMs.push(t6 - t5);
	let stepped: float64 = 0.0;
	for (let step = 0; step < STEP_COUNT; step++) {
		stepMs[step].push(stepSpent(step));
		stepped = stepped + stepSpent(step);
	}
	otherMs.push(t4 - t3 - stepped);
}

setPresentMode(PresentMode.AutoNoVsync);
voidRunConfigured(WIDTH, HEIGHT, SAMPLES, 0, init, frame);
