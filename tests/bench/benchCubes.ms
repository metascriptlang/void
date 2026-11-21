// Void's counterpart of Bevy's many_cubes stress test run with `--benchmark` (docs/VOID3D.md
// "Bevy comparison bench"): the same layouts, cube count, white material, light and camera
// step, and frame_time lines in the format of Bevy's LogDiagnosticsPlugin, so one reader parses
// both logs (scripts/frameTime.sh). BENCH_CUBES_LAYOUT is sphere (default), cube or dense;
// BENCH_CUBES_COUNT the cube count; BENCH_CUBES_SECONDS how many lines to print before exiting;
// BENCH_CUBES_SAMPLES the MSAA count (Bevy's 4 by default; the macOS window driver takes only 1,
// so a Mac run is not the Bevy-comparable arm). BENCH_CUBES_PHASES=1 also prints, at exit, the
// median CPU time of refresh, collectLights and renderFrame's steps (prepareFrame, drawToScreen and
// commit, run one by one as renderFrame runs them), prepareFrame's sub-steps (src/void3d/frameSteps.ms,
// with `other` for the rest of prepareFrame) and the door's counts of the last frame.

import { env, exit } from "std/process";
import { FrameTimeLog, positiveEnv, startFrameTimeLog, tick } from "./frameTimeLog";
import {
	Mat4, Quat, Vec3, vec3, identity, quatBetween, quatOfRotation, rotationX, rotationZ,
	identityQuat, Vec4,
} from "../../src/math/math3d";
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import {
	DOOR_STAT_DRAWS, DOOR_STAT_PIPELINE_CHANGES, DOOR_STAT_BUFFER_BYTES, DOOR_STAT_UNIFORM_APPLIES,
	DOOR_STAT_UNIFORM_RING_BYTES, doorFrameStat,
} from "../../src/gpu/doorGpu.ms";
import { PresentMode, setPresentMode } from "../../src/host/window";
import { RenderState } from "../../src/gpu/state";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";
import { Material, Phase, UniformBlock, pbrBlock } from "../../src/void3d/material";
import { PbrResponseError } from "../../src/void3d/pbrResponse";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, PBR_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { setCameraPosition } from "../../src/void3d/renderer";
import {
	Scene3D, NodeId3D, SceneError, Transform3D, LightInstance, LightKind, LightError,
	addMeshNode, addLightNode, refresh, collectLights,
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

// many_cubes.rs: a 1920x1080 window at scale factor 1, Bevy's default 4x MSAA.
const WIDTH: int32 = 1920;
const HEIGHT: int32 = 1080;
const SAMPLES: int32 = positiveEnv("BENCH_CUBES_SAMPLES", 4);
// WIDTH and HEIGHT of many_cubes.rs, which size the sphere and the cube layout.
const LAYOUT_WIDTH: float64 = 200.0;
const LAYOUT_HEIGHT: float64 = 200.0;
// Bevy draws the one mesh's half size from a seeded rng in [0.25, 0.75]; the centre stands in
// until that value is read from a Bevy run.
const HALF_SIZE: float32 = 0.5;
// --benchmark: the camera turns by 0.15 rad per second at a fixed 1/60 s step.
const CAMERA_STEP: float32 = 0.15 / 60.0;
// forwardRenderer's SCREEN_CLEAR: renderFrame clears the screen pass to opaque black.
const SCREEN_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

enum Layout {
	Sphere,
	Cube,
	Dense,
}

let context: DrawContext =
	DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH + 2 * PBR_MATERIAL_UNIFORM_LENGTH);
let forward: ForwardRenderer = makeForward();
let scene: Scene3D = Scene3D.create(context);
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let layout: Layout = layoutOf(env.get("BENCH_CUBES_LAYOUT"));
let cameraRotation: Mat4 = identity();
let cameraPosition: Vec3 = vec3(0.0, 0.0, 0.0);
let frameLog: FrameTimeLog = startFrameTimeLog(1);
const PHASES: boolean = env.get("BENCH_CUBES_PHASES") == "1";
let refreshMs: Vec<float64> = [];
let lightsMs: Vec<float64> = [];
let prepareMs: Vec<float64> = [];
let drawMs: Vec<float64> = [];
let commitMs: Vec<float64> = [];
let stepMs: Vec<Vec<float64>> = [];
let otherMs: Vec<float64> = [];
let windowStart: int32 = 0;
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

// The medians of the second just logged, so a step whose cost drifts over the run shows as it
// drifts, with the visible count the camera's turn gives that second.
function printWindow(): void {
	let line: string = `cubes.window ${frameLog.lines} frames ${(prepareMs.length as int32) - windowStart} ` +
		`visible ${forward.core.opaque.count} prepareFrame ${windowMedian(prepareMs, windowStart)}`;
	for (let step = 0; step < STEP_COUNT; step++) {
		line = line + ` ${STEP_NAMES[step]} ${windowMedian(stepMs[step], windowStart)}`;
	}
	let runs: int32 = 0;
	for (let i = 0; i < forward.core.opaque.count; i++) {
		if (i == 0 || forward.core.opaque.indices[i] != forward.core.opaque.indices[i - 1] + 1) {
			runs = runs + 1;
		}
	}
	line = line + ` runs ${runs}`;
	line = line + ` refresh ${windowMedian(refreshMs, windowStart)} bins ${scene.itemCulls.bins.length}` +
		` pairs ${scene.itemCulls.pairs.length} rowFloats ${context.rows.length}`;
	console.log(line);
	windowStart = prepareMs.length as int32;
}

function printPhases(): void {
	console.log(`cubes.framebuffer ${fbWidth()}x${fbHeight()} requested ${WIDTH}x${HEIGHT}`);
	console.log(`cubes.phase refresh ${median(refreshMs)} ms`);
	console.log(`cubes.phase collectLights ${median(lightsMs)} ms`);
	console.log(`cubes.phase prepareFrame ${median(prepareMs)} ms`);
	console.log(`cubes.phase drawToScreen ${median(drawMs)} ms`);
	console.log(`cubes.phase commit ${median(commitMs)} ms`);
	for (let step = 0; step < STEP_COUNT; step++) {
		console.log(`cubes.step ${STEP_NAMES[step]} ${median(stepMs[step])} ms`);
	}
	console.log(`cubes.step other ${median(otherMs)} ms`);
	console.log(
		`cubes.door draws ${doorFrameStat(DOOR_STAT_DRAWS)} pipelineChanges ` +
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

function layoutOf(name: string): Layout {
	if (name == "" || name == "sphere") { return Layout.Sphere; }
	if (name == "cube") { return Layout.Cube; }
	if (name == "dense") { return Layout.Dense; }
	console.log(`BENCH_CUBES_LAYOUT must be sphere, cube or dense, got ${name}`);
	unreachable;
}

// Bevy's Cuboid: six faces of four vertices, each with its own normal, 24 vertices, 36 indices.
function cuboid(half: Vec3): MeshId {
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
		const u: Vec3 = faces[f * 3 + 1];
		const v: Vec3 = faces[f * 3 + 2];
		const c: Vec3 = vec3(n.x * half.x, n.y * half.y, n.z * half.z);
		const du: Vec3 = vec3(u.x * half.x, u.y * half.y, u.z * half.z);
		const dv: Vec3 = vec3(v.x * half.x, v.y * half.y, v.z * half.z);
		const built: Result<int32, MeshError> = addQuad(
			data, c - du - dv, c + du - dv, c + du + dv, c - du + dv, n, WHITE,
		);
		if (!built.ok) { unreachable; }
	}
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

// StandardMaterial::from(Color::WHITE): metallic 0, perceptual roughness 0.5.
function whiteMaterial(): MaterialId {
	const plain: boolean = env.get("BENCH_CUBES_MATERIAL") == "lit";
	const key: ProgramKey = plain ? ProgramKey.of(Program.Lit) : ProgramKey.of(Program.Lit).withPbr();
	const values: Result<Vec<float32>, PbrResponseError> = plain ?
		Result.ok([4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]) :
		pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 });
	if (!values.ok) { unreachable; }
	const length: int32 = plain ? MATERIAL_UNIFORM_LENGTH : PBR_MATERIAL_UNIFORM_LENGTH;
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, length);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values.value).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		uniforms: reserved.value,
	});
	if (added.ok) { return added.value; }
	unreachable;
}

// Transform::looking_at(target, Vec3::Y): -Z faces the target, +X is up crossed with +Z.
function lookingAt(eye: Vec3, target: Vec3): Mat4 {
	const back: Vec3 = (eye - target).normalized();
	const across: Vec3 = vec3(0.0, 1.0, 0.0).cross(back);
	if (across.lengthSquared() == 0.0) {
		return { ...identity(), m41: eye.x, m42: eye.y, m43: eye.z };
	}
	const right: Vec3 = across.normalized();
	const up: Vec3 = back.cross(right);
	return {
		m11: right.x, m12: right.y, m13: right.z, m14: 0.0,
		m21: up.x, m22: up.y, m23: up.z, m24: 0.0,
		m31: back.x, m32: back.y, m33: back.z, m34: 0.0,
		m41: eye.x, m42: eye.y, m43: eye.z, m44: 1.0,
	};
}

function placed(position: Vec3, rotation: Quat, scale: float32): Transform3D {
	return { position: position, rotation: rotation, scale: vec3(scale, scale, scale) };
}

function addCube(mesh: MeshId, material: MaterialId, local: Transform3D): void {
	const added: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), local, mesh, material);
	if (!added.ok) {
		console.log(`benchCubes: a cube was refused, ${added.error.toString()}`);
		unreachable;
	}
}

// many_cubes.rs Layout::Sphere: a Fibonacci spiral on a sphere of radius WIDTH * 2.5, each cube
// looking at the centre, inside an inverted box of side radius * 2.2.
function sphereLayout(count: int32, mesh: MeshId, material: MaterialId): void {
	const radius: float64 = LAYOUT_WIDTH * 2.5;
	const golden: float64 = 0.5 * (1.0 + Math.sqrt(5.0));
	const epsilon: float64 = 0.36;
	for (let i = 0; i < count; i++) {
		const at: float64 = i as float64;
		const theta: float64 = Math.PI * 2.0 * (at / golden);
		const phi: float64 = Math.acos(
			1.0 - 2.0 * (at + epsilon) / ((count as float64) - 1.0 + 2.0 * epsilon),
		);
		const p: Vec3 = vec3(
			(radius * Math.cos(theta) * Math.sin(phi)) as float32,
			(radius * Math.sin(theta) * Math.sin(phi)) as float32,
			(radius * Math.cos(phi)) as float32,
		);
		addCube(mesh, material, placed(p, quatOfRotation(lookingAt(p, vec3(0.0, 0.0, 0.0))), 1.0));
	}
	const side: float32 = (radius * 2.2) as float32;
	addCube(cuboid(vec3(side * 0.5, side * 0.5, side * 0.5)), whiteMaterial(),
		placed(vec3(0.0, 0.0, 0.0), identityQuat(), -1.0));
}

// many_cubes.rs Layout::Cube: three walls and a floor of cubes 2.5 apart with a gap every tenth
// row and column, the camera at their centre inside an inverted box.
function cubeLayout(count: int32, mesh: MeshId, material: MaterialId): void {
	const scale: float32 = 2.5;
	const factor: float64 = (5.0 / 9.0) * Math.sqrt(count as float64) /
		(Math.sqrt(LAYOUT_HEIGHT) * Math.sqrt(LAYOUT_WIDTH));
	const dx: int32 = Math.ceil(LAYOUT_WIDTH * factor) as int32;
	const dy: int32 = Math.ceil(LAYOUT_HEIGHT * factor) as int32;
	for (let x = 0; x < dx; x++) {
		for (let y = 0; y < dy; y++) {
			if (x % 10 == 0 || y % 10 == 0) { continue; }
			const fx: float32 = (x as float32) * scale;
			const fy: float32 = (y as float32) * scale;
			const top: float32 = (dy as float32) * scale;
			addCube(mesh, material, placed(vec3(fx, fy, 0.0), identityQuat(), 1.0));
			addCube(mesh, material, placed(vec3(fx, top, fy), identityQuat(), 1.0));
			addCube(mesh, material, placed(vec3(fx, 0.0, fy), identityQuat(), 1.0));
			addCube(mesh, material, placed(vec3(0.0, fx, fy), identityQuat(), 1.0));
		}
	}
	cameraPosition = vec3(
		0.5 * scale * (dx as float32), 0.5 * scale * (dy as float32), 0.5 * scale * (dx as float32),
	);
	addCube(cuboid(vec3(1.1 * cameraPosition.x, 1.1 * cameraPosition.y, 1.1 * cameraPosition.z)),
		whiteMaterial(), placed(cameraPosition, identityQuat(), -1.0));
}

// many_cubes.rs Layout::Dense: a cube root of the count on a side, 1.25 apart, the camera fixed.
function denseLayout(count: int32, mesh: MeshId, material: MaterialId): void {
	const size: float32 = Math.round(Math.cbrt(count as float64)) as float32;
	const gap: float32 = 1.25;
	for (let i = 0; i < count; i++) {
		const at: float32 = i as float32;
		const x: float32 = at % size;
		const y: float32 = (at / size) % size;
		const z: float32 = at / (size * size);
		addCube(mesh, material, placed(vec3(x * gap, y * gap, z * gap), identityQuat(), 1.0));
	}
	const fixed: Mat4 = lookingAt(vec3(100.0, 90.0, 100.0), vec3(0.0, -10.0, 0.0));
	cameraRotation = { ...fixed, m41: 0.0, m42: 0.0, m43: 0.0 };
	cameraPosition = vec3(100.0, 90.0, 100.0);
}

function init(): void {
	gfxSetup();
	const count: int32 = positiveEnv("BENCH_CUBES_COUNT", 1600000);
	const mesh: MeshId = cuboid(vec3(HALF_SIZE, HALF_SIZE, HALF_SIZE));
	const material: MaterialId = whiteMaterial();
	match (layout) {
		Layout.Sphere => sphereLayout(count, mesh, material),
		Layout.Cube => cubeLayout(count, mesh, material),
		Layout.Dense => denseLayout(count, mesh, material),
	};
	// DirectionalLight, no shadows, Transform::IDENTITY.looking_at((0, -1, -1), Vec3::Y).
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0),
		radius: 0.0, power: 1.0, priority: 0,
	};
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(),
		rotation: quatBetween(vec3(0.0, 0.0, 1.0), vec3(0.0, -1.0, -1.0).normalized()),
	}, sun);
	console.log(`cubes.instances ${count}`);
	if (PHASES) {
		timeFrameSteps(true);
		for (let step = 0; step < STEP_COUNT; step++) { stepMs.push([]); }
	}
	// BENCH_CUBES_TURN: start the camera that many fixed steps into its turn.
	if (layout != Layout.Dense && env.get("BENCH_CUBES_TURN") != "") {
		for (let step = 0; step < positiveEnv("BENCH_CUBES_TURN", 1); step++) {
			cameraRotation = cameraRotation * rotationZ(CAMERA_STEP) * rotationX(CAMERA_STEP);
		}
	}
	frameLog = startFrameTimeLog(positiveEnv("BENCH_CUBES_SECONDS", 30));
}

function cameraView(): CameraView {
	const world: Mat4 = {
		...cameraRotation, m41: cameraPosition.x, m42: cameraPosition.y, m43: cameraPosition.z,
	};
	const request: Camera3D = {
		position: cameraPosition, yaw: 0.0, pitch: 0.0, orientation: null,
		nearPlane: 0.1, farPlane: 1000.0,
		projection: { kind: ProjectionKind.Perspective, fovY: (Math.PI / 4.0) as float32 },
	};
	const camera: Result<Camera3D, CameraError> = Camera3D.fromWorld(world, request);
	if (!camera.ok) { unreachable; }
	const view: Result<CameraView, CameraError> = camera.value.resolve(fbWidth(), fbHeight());
	if (view.ok) { return view.value; }
	unreachable;
}

function frame(): void {
	const linesBefore: int32 = frameLog.lines;
	const done: boolean = tick(frameLog, performance.now());
	if (PHASES && frameLog.lines != linesBefore) { printWindow(); }
	if (done) {
		console.log(`cubes.frames ${frameLog.frames}`);
		if (PHASES) { printPhases(); }
		exit(0);
	}
	// move_camera: rotate_z then rotate_x, both about the world axes, by the fixed step.
	if (layout != Layout.Dense) {
		cameraRotation = cameraRotation * rotationZ(CAMERA_STEP) * rotationX(CAMERA_STEP);
	}
	const t0: float64 = performance.now();
	const _drawn: int32 = refresh(scene, items);
	const t1: float64 = performance.now();
	const lit: Result<int32, LightError> = collectLights(scene, lights);
	const t2: float64 = performance.now();
	if (!lit.ok) {
		console.log(`benchCubes: the light was refused, ${lit.error.toString()}`);
		unreachable;
	}
	setCameraPosition(forward.core, cameraPosition);
	cameraView().writeCameraBlock(cameraValues);
	if (PHASES) {
		phasedFrame(t0, t1, t2);
		return;
	}
	const drawn: Result<int32, ForwardError> =
		renderFrame(
			forward, items, cameraValues, lights, fbWidth(), fbHeight(), scene.itemCulls,
		);
	if (!drawn.ok) {
		console.log(`benchCubes: the frame was refused, ${drawn.error.toString()}`);
		unreachable;
	}
}

function phasedFrame(t0: float64, t1: float64, t2: float64): void {
	clearFrameSteps();
	const t3: float64 = performance.now();
	const prepared: Result<int32, ForwardError> =
		prepareFrame(
			forward, items, cameraValues, lights, fbWidth(), fbHeight(), scene.itemCulls,
		);
	if (!prepared.ok) {
		console.log(`benchCubes: the frame was refused, ${prepared.error.toString()}`);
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
