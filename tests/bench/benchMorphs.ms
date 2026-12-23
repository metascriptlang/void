// Void's counterpart of Bevy's many_morph_targets stress test at 451aa55b1 (docs/VOID3D.md "Bevy
// comparison bench", row 5), defaults only: 1024 MorphStressTest.gltf on a 5 x 3 grid, each playing
// one of its three weight clips at 0.5 to 1.4 times speed, a near camera, a sun without shadows and an
// ambient brightness of 1000. The model is Bevy's and not committed: BENCH_MORPHS_GLTF names it.
// BENCH_MORPHS_COUNT, _SECONDS, _SAMPLES and _PHASES are benchFoxes' settings.

import { env, exit } from "std/process";
import { readFile } from "std/fs";
import { FrameTimeLog, positiveEnv, startFrameTimeLog, tick, lastFrameSeconds } from "./frameTimeLog";
import { cubesCamera, lookingAt } from "./cubesLayout";
import { Vec3, Vec4, vec3, axisAngle } from "../../src/math/math3d";
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import {
	DOOR_STAT_DRAWS, DOOR_STAT_BUFFER_BYTES, DOOR_STAT_RESIDENT_BUFFER_BYTES, doorFrameStat,
} from "../../src/gpu/doorGpu.ms";
import { PresentMode, setPresentMode } from "../../src/host/window";
import { RenderState } from "../../src/gpu/state";
import {
	PBR_MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import { DrawContext, DrawItem } from "../../src/void3d/draw";
import { CameraView } from "../../src/void3d/camera";
import { setCameraPosition, setCameraView } from "../../src/void3d/renderer";
import {
	Scene3D, NodeId3D, Transform3D, LightInstance, LightKind, LightError, SceneSyncError,
	addGroup, addLightNode, refresh, collectLights, setAmbient, syncWorld, syncSceneGeometry,
} from "../../src/void3d/scene";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, prepareFrame, drawToScreen,
} from "../../src/void3d/forwardRenderer";
import { endPass, commit } from "../../src/gpu/door";
import { beginScreenPass } from "../../src/gpu/target";
import {
	GltfData, GltfDiagnostic, GltfMaterialImport, loadGltfDetailed, describe,
} from "../../src/void3d/gltf";
import {
	GltfAssets, GltfSceneError, GltfNodeBinding, GltfMorphPose, GltfMorphPoseError,
	addGltfAssets, addGltfBoundNodes, bindMorphPose, sampleMorphPose,
} from "../../src/void3d/gltfScene";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 1920;
const HEIGHT: int32 = 1080;
const SAMPLES: int32 = positiveEnv("BENCH_MORPHS_SAMPLES", 4);
const COUNT: int32 = positiveEnv("BENCH_MORPHS_COUNT", 1024);
const PHASES: boolean = env.get("BENCH_MORPHS_PHASES") == "1";
const CLEAR: Vec4 = { x: 43.0 / 255.0, y: 44.0 / 255.0, z: 47.0 / 255.0, w: 1.0 };
const EXPOSURE: float64 = Math.pow(2.0, -9.7) / 1.2;
const SUN_POWER: float32 = (10000.0 * EXPOSURE) as float32;
const AMBIENT: float32 = (1000.0 * EXPOSURE) as float32;
const COLUMNS: int32 = Math.ceil(Math.sqrt(COUNT as float64)) as int32;
const ROWS: int32 = (COUNT + COLUMNS - 1) / COLUMNS;
const EYE: Vec3 = vec3(0.0, 0.0, (COLUMNS as float32) * 4.0);
const PHASE_NAMES: Vec<string> = [
	"pose", "syncWorld", "syncGeometry", "refreshRest", "prepareFrame", "drawToScreen", "commit",
	"cpuFrame",
];

let context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + 4 * PBR_MATERIAL_UNIFORM_LENGTH,
);
let forward: ForwardRenderer = makeForward();
let scene: Scene3D = Scene3D.create(context);
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let frameLog: FrameTimeLog = startFrameTimeLog(1);
let poses: Vec<GltfMorphPose> = [];
let clipSeconds: Vec<float64> = [];
let elapsed: float64 = 0.0;
let phaseMs: Vec<Vec<float64>> = [];

function stop(message: string): void {
	console.log(`benchMorphs: ${message}`);
	unreachable;
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, CLEAR);
	if (made.ok) { return made.value; }
	unreachable;
}

function median(samples: Readonly<Span<float64>>): float64 {
	let sorted: Vec<float64> = [];
	for (const sample of samples) { sorted.push(sample); }
	sorted.sortBy((a: float64, b: float64): number => a - b);
	return sorted[(sorted.length as int32) / 2];
}

function loadModel(): GltfData {
	const path: string = env.get("BENCH_MORPHS_GLTF");
	if (path == "") { stop("BENCH_MORPHS_GLTF must name MorphStressTest.gltf"); unreachable; }
	const file = readFile(path);
	if (!file.ok) { stop(`${path} could not be read`); unreachable; }
	const data: Result<GltfData, GltfDiagnostic> =
		loadGltfDetailed(file.value, [], path, GltfMaterialImport.Pbr);
	if (data.ok) { return data.value; }
	stop(data.error.describe());
	unreachable;
}

function clipDuration(data: GltfData, clip: int32): float64 {
	let longest: float64 = 0.0;
	for (const track of data.animations[clip].weightTracks) {
		const times = track.curve.times;
		longest = Math.max(longest, times[(times.length as int32) - 1] as float64);
	}
	return longest;
}

function addModel(data: GltfData, assets: GltfAssets, index: int32): void {
	const x: float32 = 2.5 + 5.0 * (((index % COLUMNS) as float32) - (COLUMNS as float32) * 0.5);
	const y: float32 = -2.2 - 3.0 * (((index / COLUMNS) as float32) - (ROWS as float32) * 0.5);
	const group: NodeId3D =
		addGroup(scene, scene.rootId(), { ...Transform3D.identity(), position: vec3(x, y, 0.0) });
	const bound: Result<GltfNodeBinding, GltfSceneError> =
		addGltfBoundNodes(scene, group, data, assets.bindings);
	if (!bound.ok) { stop(`model ${index} was refused, ${bound.error.toString()}`); unreachable; }
	const pose: Result<GltfMorphPose, GltfMorphPoseError> = GltfMorphPose.bindMorphPose(
		bound.value.morphs, data.animations[index % (clipSeconds.length as int32)].weightTracks);
	if (!pose.ok) { stop(`model ${index} has no clip, ${pose.error.toString()}`); unreachable; }
	poses.push(pose.value);
}

function init(): void {
	gfxSetup();
	const data: GltfData = loadModel();
	for (let clip = 0; clip < (data.animations.length as int32); clip++) {
		clipSeconds.push(clipDuration(data, clip));
	}
	const assets: Result<GltfAssets, GltfSceneError> = addGltfAssets(
		context, data, { pass: RenderState.defaults(), block: [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0] },
	);
	if (!assets.ok) { stop(`the model's assets were refused, ${assets.error.toString()}`); unreachable; }
	for (let i = 0; i < COUNT; i++) { addModel(data, assets.value, i); }
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0), radius: 0.0, power: SUN_POWER, priority: 0,
	};
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(), rotation: axisAngle(vec3(0.0, 1.0, 0.0), Math.PI as float32),
	}, sun);
	setAmbient(scene, vec3(AMBIENT, AMBIENT, AMBIENT));
	console.log(`morphs.count ${COUNT} grid ${COLUMNS}x${ROWS} clips ${clipSeconds.length}`);
	for (const _name of PHASE_NAMES) { phaseMs.push([]); }
	frameLog = startFrameTimeLog(positiveEnv("BENCH_MORPHS_SECONDS", 30));
}

function poseModels(): void {
	for (let i = 0; i < (poses.length as int32); i++) {
		const speed: float64 = ((i as float64) * 0.1) % 1.0 + 0.5;
		const seconds: float64 = (elapsed * speed) % clipSeconds[i % (clipSeconds.length as int32)];
		const sampled: Result<int32, GltfMorphPoseError> = poses[i].sampleMorphPose(seconds);
		if (!sampled.ok) { stop(`a model's weights were refused, ${sampled.error.toString()}`); unreachable; }
	}
}

function printPhases(): void {
	console.log(`morphs.framebuffer ${fbWidth()}x${fbHeight()} requested ${WIDTH}x${HEIGHT}`);
	for (let phase = 0; phase < (PHASE_NAMES.length as int32); phase++) {
		console.log(`morphs.phase ${PHASE_NAMES[phase]} ${median(phaseMs[phase])} ms`);
	}
	console.log(
		`morphs.door draws ${doorFrameStat(DOOR_STAT_DRAWS)} bufferBytes ` +
		`${doorFrameStat(DOOR_STAT_BUFFER_BYTES)} residentBufferBytes ` +
		`${doorFrameStat(DOOR_STAT_RESIDENT_BUFFER_BYTES)}`,
	);
}

function frame(): void {
	if (tick(frameLog, performance.now())) {
		console.log(`morphs.frames ${frameLog.frames}`);
		if (PHASES) { printPhases(); }
		exit(0);
	}
	elapsed = elapsed + lastFrameSeconds(frameLog);
	let marks: Vec<float64> = [performance.now()];
	poseModels();
	marks.push(performance.now());
	const _moved: int32 = syncWorld(scene);
	marks.push(performance.now());
	const geometry: Result<int32, SceneSyncError> = syncSceneGeometry(scene);
	if (!geometry.ok) { stop(`the morph sync was refused, ${geometry.error.toString()}`); unreachable; }
	marks.push(performance.now());
	const _drawn: int32 = refresh(scene, items);
	const lit: Result<int32, LightError> = collectLights(scene, lights);
	if (!lit.ok) { stop(`a light was refused, ${lit.error.toString()}`); unreachable; }
	const view: CameraView = cubesCamera(lookingAt(EYE, vec3(0.0, 0.0, 0.0)), EYE, fbWidth(), fbHeight());
	setCameraPosition(forward.core, EYE);
	setCameraView(forward.core, view);
	view.writeCameraBlock(cameraValues);
	marks.push(performance.now());
	const prepared: Result<int32, ForwardError> =
		prepareFrame(forward, items, cameraValues, lights, fbWidth(), fbHeight(), scene.itemCulls);
	if (!prepared.ok) { stop(`the frame was refused, ${prepared.error.toString()}`); unreachable; }
	marks.push(performance.now());
	beginScreenPass(CLEAR);
	drawToScreen(forward);
	endPass();
	marks.push(performance.now());
	commit();
	marks.push(performance.now());
	for (let phase = 0; phase + 1 < (marks.length as int32); phase++) {
		phaseMs[phase].push(marks[phase + 1] - marks[phase]);
	}
	phaseMs[(PHASE_NAMES.length as int32) - 1].push(marks[(marks.length as int32) - 1] - marks[0]);
}

setPresentMode(PresentMode.AutoNoVsync);
voidRunConfigured(WIDTH, HEIGHT, SAMPLES, 0, init, frame);
