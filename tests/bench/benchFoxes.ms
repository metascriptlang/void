// Void's counterpart of Bevy's many_foxes stress test (docs/VOID3D.md "Bevy comparison bench",
// row 4): FOX_COUNT skinned Fox.glb scenes in concentric rings 2 m apart, spaced at least 2 m
// round each ring, scale 0.01, the rings turning in opposite directions at 2 m/s, each fox
// playing glTF animation 2 (Run) on repeat, desynchronised by a per-fox seek unless
// BENCH_FOXES_SYNC=1; a 5000 x 5000 plane, a sun with four cascades (first far bound 0.9 radius,
// maximum 2.8 radius) and a camera at (1.25, 0.5, 1.5) x 0.8 radius looking at 0.2 of its
// ground position; a 1920x1080 window at scale factor 1 and frame_time lines in the format of
// Bevy's LogDiagnosticsPlugin (scripts/frameTime.sh). Fox.glb is third-party and not committed:
// BENCH_FOXES_GLB names it. BENCH_FOXES_COUNT is the fox count, BENCH_FOXES_SECONDS how many lines
// to print before exiting, BENCH_FOXES_SAMPLES the MSAA count (4 by default as Bevy; the macOS
// window driver takes only 1). BENCH_FOXES_PHASES=1 also prints one `foxes.window` line a second
// and, at exit, the median CPU time of each frame phase and prepareFrame's steps as benchLights does.

import { env, exit } from "std/process";
import { readFileBytes } from "std/fs";
import { FrameTimeLog, positiveEnv, startFrameTimeLog, tick, lastFrameSeconds } from "./frameTimeLog";
import { cubesCamera, lookingAt } from "./cubesLayout";
import {
	Mat4, Quat, Vec3, Vec4, vec3, identityQuat, axisAngle, quatBetween,
} from "../../src/math/math3d";
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import {
	DOOR_STAT_DRAWS, DOOR_STAT_PIPELINE_CHANGES, DOOR_STAT_BUFFER_BYTES, DOOR_STAT_UNIFORM_APPLIES,
	DOOR_STAT_UNIFORM_RING_BYTES, doorFrameStat,
} from "../../src/gpu/doorGpu.ms";
import { PresentMode, setPresentMode } from "../../src/host/window";
import { RenderState } from "../../src/gpu/state";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";
import { Material, Phase, ShadowCasting, UniformBlock, pbrBlock } from "../../src/void3d/material";
import { PbrResponseError } from "../../src/void3d/pbrResponse";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, declares, withShadowed,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import { CameraView } from "../../src/void3d/camera";
import { Frustum3D, fromMatrix, intersectsSphere } from "../../src/void3d/frustum";
import { attachShadow, setCameraPosition, setCameraView } from "../../src/void3d/renderer";
import { CascadeConfig, CascadeError, cascadeBounds } from "../../src/void3d/cascades";
import {
	DirShadowMap, ShadowError, DIR_SHADOW_UNIFORM_LENGTH, create, setCascades,
} from "../../src/void3d/dirShadowMap";
import {
	Scene3D, NodeId3D, SceneError, SceneSyncError, Transform3D, LightInstance, LightKind, LightError,
	addGroup, addMeshNode, addLightNode, setLocal, refresh, collectLights, setAmbient, syncWorld,
	syncSceneGeometry, worldOf,
} from "../../src/void3d/scene";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame, prepareFrame, drawToScreen,
} from "../../src/void3d/forwardRenderer";
import { endPass, commit } from "../../src/gpu/door";
import {
	STEP_COUNT, timeFrameSteps, clearFrameSteps, stepSpent,
} from "../../src/void3d/frameSteps";
import { beginScreenPass } from "../../src/gpu/target";
import { GltfData, GltfDiagnostic, loadGlbDetailed, describe } from "../../src/void3d/gltf";
import {
	GltfAssets, GltfSceneError, GltfNodeBinding, addGltfAssets, addGltfBoundNodes,
} from "../../src/void3d/gltfScene";
import { GltfPose, GltfPoseError, bind, samplePose } from "../../src/void3d/gltfPose";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// many_foxes.rs: a 1920x1080 window at scale factor 1, Bevy's default 4x MSAA.
const WIDTH: int32 = 1920;
const HEIGHT: int32 = 1080;
const SAMPLES: int32 = positiveEnv("BENCH_FOXES_SAMPLES", 4);
const FOX_COUNT: int32 = positiveEnv("BENCH_FOXES_COUNT", 1000);
const SYNC: boolean = env.get("BENCH_FOXES_SYNC") == "1";
const RING_SPACING: float64 = 2.0;
const FOX_SPACING: float64 = 2.0;
const FOX_SCALE: float32 = 0.01;
const FOX_SPEED: float64 = 2.0;
// Fox.glb lists Survey, Walk, Run; many_foxes.rs plays GltfAssetLabel::Animation(2) first.
const RUN_CLIP: int32 = 2;
const SHADOW_MAP_SIZE: int32 = 2048;
// A sphere round a fox's origin that holds it, for counting the foxes the camera sees.
const FOX_RADIUS: float32 = 1.2;
// ClearColor's default, srgb (43, 44, 47).
const CLEAR: Vec4 = { x: 43.0 / 255.0, y: 44.0 / 255.0, z: 47.0 / 255.0, w: 1.0 };
// Bevy's default camera exposure 2^-9.7 / 1.2 scales DirectionalLight's 10000 lux (AMBIENT_DAYLIGHT)
// and AmbientLight's default brightness of 80.
const EXPOSURE: float64 = Math.pow(2.0, -9.7) / 1.2;
const SUN_POWER: float32 = (10000.0 * EXPOSURE) as float32;
const AMBIENT: float32 = (80.0 * EXPOSURE) as float32;
const UP: Vec3 = vec3(0.0, 1.0, 0.0);

let context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + DIR_SHADOW_UNIFORM_LENGTH + 6 * PBR_MATERIAL_UNIFORM_LENGTH,
);
let forward: ForwardRenderer = makeForward();
let shadow: DirShadowMap = makeShadow();
let scene: Scene3D = Scene3D.create(context);
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let frameLog: FrameTimeLog = startFrameTimeLog(1);
let ringNodes: Vec<NodeId3D> = [];
let ringTurn: Vec<float64> = [];
let ringRotations: Vec<Quat> = [];
let foxGroups: Vec<NodeId3D> = [];
let foxPoses: Vec<GltfPose> = [];
let foxSeeks: Vec<float64> = [];
let jointsPerFox: int32 = 0;
let clipSeconds: float64 = 0.0;
let elapsed: float64 = 0.0;
let cameraPosition: Vec3 = vec3(0.0, 0.0, 0.0);
let cameraTarget: Vec3 = vec3(0.0, 0.0, 0.0);
const PHASES: boolean = env.get("BENCH_FOXES_PHASES") == "1";
let ringsMs: Vec<float64> = [];
let sampleMs: Vec<float64> = [];
let worldMs: Vec<float64> = [];
let skinMs: Vec<float64> = [];
let refreshMs: Vec<float64> = [];
let lightsMs: Vec<float64> = [];
let prepareMs: Vec<float64> = [];
let drawMs: Vec<float64> = [];
let commitMs: Vec<float64> = [];
let stepMs: Vec<Vec<float64>> = [];
let otherMs: Vec<float64> = [];
let cpuMs: Vec<float64> = [];
let windowStart: int32 = 0;
const STEP_NAMES: Vec<string> = [
	"pickMeshLods", "checkItems", "frameBlocks", "collectVisible", "sortByMaterial",
	"sortOthers", "stageCut", "stageRows", "appendRows", "drawLoop",
];

function stop(message: string): void {
	console.log(`benchFoxes: ${message}`);
	unreachable;
}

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

function foxesInView(view: CameraView): int32 {
	const frustum: Frustum3D = Frustum3D.fromMatrix(view.viewProj);
	let seen: int32 = 0;
	for (const group of foxGroups) {
		const world: Result<Mat4, SceneError> = scene.worldOf(group);
		if (!world.ok) { stop(`a fox group has no world, ${world.error.toString()}`); unreachable; }
		const centre: Vec3 = vec3(world.value.m41, world.value.m42 + 0.5, world.value.m43);
		if (frustum.intersectsSphere(centre, FOX_RADIUS)) { seen = seen + 1; }
	}
	return seen;
}

function printWindow(): void {
	const seen: int32 = foxesInView(cameraView());
	let line: string = `foxes.window ${frameLog.lines} frames ${(prepareMs.length as int32) - windowStart} ` +
		`foxes ${FOX_COUNT} inView ${seen} jointsInView ${seen * jointsPerFox} items ${items.length} ` +
		`prepareFrame ${windowMedian(prepareMs, windowStart)}`;
	for (let step = 0; step < STEP_COUNT; step++) {
		line = line + ` ${STEP_NAMES[step]} ${windowMedian(stepMs[step], windowStart)}`;
	}
	line = line + ` rings ${windowMedian(ringsMs, windowStart)} samplePose ${windowMedian(sampleMs, windowStart)}` +
		` syncWorld ${windowMedian(worldMs, windowStart)} skinSync ${windowMedian(skinMs, windowStart)}` +
		` refreshRest ${windowMedian(refreshMs, windowStart)} cpuFrame ${windowMedian(cpuMs, windowStart)}`;
	console.log(line);
	windowStart = prepareMs.length as int32;
}

function printPhases(): void {
	console.log(`foxes.framebuffer ${fbWidth()}x${fbHeight()} requested ${WIDTH}x${HEIGHT}`);
	console.log(`foxes.phase rings ${median(ringsMs)} ms`);
	console.log(`foxes.phase samplePose ${median(sampleMs)} ms`);
	console.log(`foxes.phase syncWorld ${median(worldMs)} ms`);
	console.log(`foxes.phase skinSync ${median(skinMs)} ms`);
	console.log(`foxes.phase refreshRest ${median(refreshMs)} ms`);
	console.log(`foxes.phase collectLights ${median(lightsMs)} ms`);
	console.log(`foxes.phase prepareFrame ${median(prepareMs)} ms`);
	console.log(`foxes.phase drawToScreen ${median(drawMs)} ms`);
	console.log(`foxes.phase commit ${median(commitMs)} ms`);
	console.log(`foxes.phase cpuFrame ${median(cpuMs)} ms`);
	for (let step = 0; step < STEP_COUNT; step++) {
		console.log(`foxes.step ${STEP_NAMES[step]} ${windowMedian(stepMs[step], 0)} ms`);
	}
	console.log(`foxes.step other ${median(otherMs)} ms`);
	console.log(
		`foxes.door draws ${doorFrameStat(DOOR_STAT_DRAWS)} pipelineChanges ` +
		`${doorFrameStat(DOOR_STAT_PIPELINE_CHANGES)} bufferBytes ${doorFrameStat(DOOR_STAT_BUFFER_BYTES)} ` +
		`uniformApplies ${doorFrameStat(DOOR_STAT_UNIFORM_APPLIES)} uniformRingBytes ` +
		`${doorFrameStat(DOOR_STAT_UNIFORM_RING_BYTES)}`,
	);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, CLEAR);
	if (made.ok) { return made.value; }
	unreachable;
}

function makeShadow(): DirShadowMap {
	const made: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, SHADOW_MAP_SIZE);
	if (made.ok) { return made.value; }
	stop(`the shadow map was refused, ${made.error.toString()}`);
	unreachable;
}

function srgbToLinear(value: float64): float32 {
	if (value <= 0.04045) { return (value / 12.92) as float32; }
	return Math.pow((value + 0.055) / 1.055, 2.4) as float32;
}

function loadFox(): GltfData {
	const path: string = env.get("BENCH_FOXES_GLB");
	if (path == "") { stop("BENCH_FOXES_GLB must name Fox.glb"); unreachable; }
	const file = readFileBytes(path);
	if (!file.ok) { stop(`${path} could not be read`); unreachable; }
	const bytes: Vec<uint8> = [...file.value];
	const data: Result<GltfData, GltfDiagnostic> = loadGlbDetailed(bytes, path);
	if (data.ok) { return data.value; }
	stop(data.error.describe());
	unreachable;
}

// Plane3d::default().mesh().size(5000, 5000): one quad facing +y, the Color::srgb(0.3, 0.5, 0.3)
// base colour as its vertex colour.
function planeMesh(): MeshId {
	const half: float32 = 2500.0;
	const colour: Rgba = {
		red: srgbToLinear(0.3), green: srgbToLinear(0.5), blue: srgbToLinear(0.3), alpha: 1.0,
	};
	let data: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addQuad(
		data, vec3(-half, 0.0, half), vec3(half, 0.0, half), vec3(half, 0.0, -half),
		vec3(-half, 0.0, -half), UP, colour,
	);
	if (!built.ok) { stop(`the plane was refused, ${built.error.toString()}`); unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (uploaded.ok) { return uploaded.value; }
	stop(`the plane was not uploaded, ${uploaded.error.toString()}`);
	unreachable;
}

// StandardMaterial from a colour alone: metallic 0, perceptual roughness 0.5, receiving the sun's
// shadow.
function planeMaterial(): MaterialId {
	const key: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const values: Result<Vec<float32>, PbrResponseError> =
		pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 });
	if (!values.ok) { stop("the plane's block was refused"); unreachable; }
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { stop("the plane's uniforms were refused"); unreachable; }
	if (!writeUniforms(context, reserved.value, values.value).ok) { stop("the plane's block was not written"); unreachable; }
	const keyed: Material = {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		uniforms: reserved.value,
	};
	const material: Material = keyed.withShadows(ShadowCasting.On, true);
	const added: Result<MaterialId, MaterialError> = addMaterial(context, material);
	if (added.ok) { return added.value; }
	stop(`the plane's material was refused, ${added.error.toString()}`);
	unreachable;
}

// addGltfAssets keys a material without `shadowed`, so a fox would cast and never receive; where
// the build declares the shadowed key, the material is rewritten to receive as Bevy's does.
function receiveShadows(assets: GltfAssets): void {
	let received: int32 = 0;
	for (const id of assets.materials) {
		const key: ProgramKey = context.materials[id.index].program.withShadowed();
		if (declares(key)) {
			context.materials[id.index].program = key;
			received = received + 1;
		}
	}
	console.log(`foxes.materials ${assets.materials.length} receiving ${received}`);
}

function addFox(
	data: GltfData,
	assets: GltfAssets,
	ring: NodeId3D,
	position: Vec3,
	rotation: Quat,
	index: int32,
): void {
	const local: Transform3D = {
		position: position, rotation: rotation, scale: vec3(FOX_SCALE, FOX_SCALE, FOX_SCALE),
	};
	const group: NodeId3D = addGroup(scene, ring, local);
	const bound: Result<GltfNodeBinding, GltfSceneError> =
		addGltfBoundNodes(scene, group, data, assets.bindings);
	if (!bound.ok) { stop(`a fox scene was refused, ${bound.error.toString()}`); unreachable; }
	const pose: Result<GltfPose, GltfPoseError> =
		GltfPose.bind(scene, bound.value.nodes, data.animations[RUN_CLIP].tracks);
	if (!pose.ok) { stop(`a fox's animation was refused, ${pose.error.toString()}`); unreachable; }
	foxGroups.push(group);
	foxPoses.push(pose.value);
	// The player seeks to entity.index() / 10 seconds unless run in sync; the fox's own index
	// stands for the entity's.
	foxSeeks.push(SYNC ? 0.0 : (index as float64) / 10.0);
}

function clipDuration(data: GltfData): float64 {
	let longest: float64 = 0.0;
	for (const track of data.animations[RUN_CLIP].tracks) {
		const times = track.curve.times;
		const last: float64 = times[(times.length as int32) - 1] as float64;
		if (last > longest) { longest = last; }
	}
	return longest;
}

// many_foxes.rs setup: rings of radius 2, 4, ... each holding as many foxes as fit 2 m apart,
// the rings alternately turning counter-clockwise (faces +z reversed) and clockwise.
function spawnFoxes(data: GltfData, assets: GltfAssets): float64 {
	let ringIndex: int32 = 0;
	let radius: float64 = RING_SPACING;
	let remaining: int32 = FOX_COUNT;
	let spawned: int32 = 0;
	while (remaining > 0) {
		const counterClockwise: boolean = ringIndex % 2 == 0;
		const base: Quat = counterClockwise ? axisAngle(UP, Math.PI as float32) : identityQuat();
		const ring: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
		ringNodes.push(ring);
		ringTurn.push(counterClockwise ? 1.0 : -1.0);
		ringRotations.push(identityQuat());
		const circumference: float64 = Math.PI * 2.0 * radius;
		const perRing: int32 = Math.min(Math.floor(circumference / FOX_SPACING), remaining as float64) as int32;
		const step: float64 = circumference / ((perRing as float64) * radius);
		for (let i = 0; i < perRing; i++) {
			const angle: float64 = (i as float64) * step;
			const position: Vec3 = vec3(
				(radius * Math.cos(angle)) as float32, 0.0, (radius * Math.sin(angle)) as float32,
			);
			addFox(data, assets, ring, position, base * axisAngle(UP, (-angle) as float32), spawned);
			spawned = spawned + 1;
		}
		remaining = remaining - perRing;
		radius = radius + RING_SPACING;
		ringIndex = ringIndex + 1;
	}
	console.log(`foxes.rings ${ringIndex} lastRadius ${radius - RING_SPACING}`);
	return radius;
}

// Quat::from_euler(EulerRot::ZYX, 0.0, 1.0, -PI / 4.) is Ry(1) after Rx(-PI / 4); a Bevy light
// travels along its -z, Void's along +z, so the rotation takes +z to that travel direction.
function sunRotation(): Quat {
	const down: float64 = Math.SQRT1_2;
	const yaw: float64 = 1.0;
	const travel: Vec3 = vec3(
		(-down * Math.sin(yaw)) as float32, -down as float32, (-down * Math.cos(yaw)) as float32,
	);
	return quatBetween(vec3(0.0, 0.0, 1.0), travel.normalized());
}

function init(): void {
	gfxSetup();
	const data: GltfData = loadFox();
	if (data.animations.length <= RUN_CLIP || data.animations[RUN_CLIP].name != "Run") {
		stop("animation 2 of the file is not Run");
	}
	jointsPerFox = data.skins[0].joints.length as int32;
	clipSeconds = clipDuration(data);
	const loaded: Result<GltfAssets, GltfSceneError> = addGltfAssets(
		context, data, { pass: RenderState.defaults(), block: [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0] },
	);
	if (!loaded.ok) { stop(`the file's assets were refused, ${loaded.error.toString()}`); unreachable; }
	receiveShadows(loaded.value);
	const radius: float64 = spawnFoxes(data, loaded.value);
	const ground: Result<NodeId3D, SceneError> = addMeshNode(
		scene, scene.rootId(), Transform3D.identity(), planeMesh(), planeMaterial(),
	);
	if (!ground.ok) { stop(`the plane was refused, ${ground.error.toString()}`); unreachable; }
	const zoom: float64 = 0.8;
	cameraPosition = vec3(
		(radius * 1.25 * zoom) as float32, (radius * 0.5 * zoom) as float32, (radius * 1.5 * zoom) as float32,
	);
	cameraTarget = vec3(0.2 * cameraPosition.x, 0.0, 0.2 * cameraPosition.z);
	const config: CascadeConfig = {
		bounds: cascadeBounds(4, (0.9 * radius) as float32, (2.8 * radius) as float32),
		overlap: 0.2, minimumDistance: 0.1,
	};
	const cascaded: Result<int32, CascadeError> = shadow.setCascades(config);
	if (!cascaded.ok) { stop(`the cascades were refused, ${cascaded.error.toString()}`); unreachable; }
	attachShadow(forward.core, shadow);
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0),
		radius: 0.0, power: SUN_POWER, priority: 0,
	};
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(), rotation: sunRotation(),
	}, sun);
	setAmbient(scene, vec3(AMBIENT, AMBIENT, AMBIENT));
	console.log(
		`foxes.count ${FOX_COUNT} jointsPerFox ${jointsPerFox} clipSeconds ${clipSeconds} sync ${SYNC} ` +
		`cascades ${cascaded.value} shadowMap ${SHADOW_MAP_SIZE}`,
	);
	if (PHASES) {
		timeFrameSteps(true);
		for (let step = 0; step < STEP_COUNT; step++) { stepMs.push([]); }
	}
	frameLog = startFrameTimeLog(positiveEnv("BENCH_FOXES_SECONDS", 30));
}

function cameraView(): CameraView {
	return cubesCamera(
		lookingAt(cameraPosition, cameraTarget), cameraPosition, fbWidth(), fbHeight(),
	);
}

// update_fox_rings: each ring's rotate_y by its angular velocity speed / radius times the delta.
function turnRings(delta: float64): void {
	for (let i = 0; i < (ringNodes.length as int32); i++) {
		const radius: float64 = RING_SPACING * ((i as float64) + 1.0);
		const turn: float32 = (ringTurn[i] * FOX_SPEED / radius * delta) as float32;
		ringRotations[i] = axisAngle(UP, turn) * ringRotations[i];
		setLocal(scene, ringNodes[i], { ...Transform3D.identity(), rotation: ringRotations[i] });
	}
}

// The player's repeat: each fox's seek plus the time run, wrapped over the clip.
function poseFoxes(): void {
	for (let i = 0; i < (foxPoses.length as int32); i++) {
		const seconds: float64 = (foxSeeks[i] + elapsed) % clipSeconds;
		const written: Result<int32, GltfPoseError> = foxPoses[i].samplePose(seconds);
		if (!written.ok) { stop(`a fox's pose was refused, ${written.error.toString()}`); unreachable; }
	}
}

function frame(): void {
	const linesBefore: int32 = frameLog.lines;
	const done: boolean = tick(frameLog, performance.now());
	if (PHASES && frameLog.lines != linesBefore) { printWindow(); }
	if (done) {
		console.log(`foxes.frames ${frameLog.frames}`);
		if (PHASES) { printPhases(); }
		exit(0);
	}
	const delta: float64 = lastFrameSeconds(frameLog);
	elapsed = elapsed + delta;
	const t0: float64 = performance.now();
	turnRings(delta);
	const t1: float64 = performance.now();
	poseFoxes();
	const t2: float64 = performance.now();
	if (PHASES) { phasedFrame(t0, t1, t2); return; }
	const _drawn: int32 = refresh(scene, items);
	const lit: Result<int32, LightError> = collectLights(scene, lights);
	if (!lit.ok) { stop(`a light was refused, ${lit.error.toString()}`); unreachable; }
	setCameraPosition(forward.core, cameraPosition);
	const view: CameraView = cameraView();
	setCameraView(forward.core, view);
	view.writeCameraBlock(cameraValues);
	const rendered: Result<int32, ForwardError> =
		renderFrame(forward, items, cameraValues, lights, fbWidth(), fbHeight(), scene.itemCulls);
	if (!rendered.ok) { stop(`the frame was refused, ${rendered.error.toString()}`); unreachable; }
}

// The scene's sync split into its parts before refresh, so the skin's palette work reads apart
// from the draw list's; refresh then finds the matrices and palettes current.
function phasedFrame(t0: float64, t1: float64, t2: float64): void {
	const _moved: int32 = syncWorld(scene);
	const t3: float64 = performance.now();
	const geometry: Result<int32, SceneSyncError> = syncSceneGeometry(scene);
	if (!geometry.ok) { stop(`the skin sync was refused, ${geometry.error.toString()}`); unreachable; }
	const t4: float64 = performance.now();
	const _drawn: int32 = refresh(scene, items);
	const t5: float64 = performance.now();
	const lit: Result<int32, LightError> = collectLights(scene, lights);
	const t6: float64 = performance.now();
	if (!lit.ok) { stop(`a light was refused, ${lit.error.toString()}`); unreachable; }
	setCameraPosition(forward.core, cameraPosition);
	const view: CameraView = cameraView();
	setCameraView(forward.core, view);
	view.writeCameraBlock(cameraValues);
	clearFrameSteps();
	const t7: float64 = performance.now();
	const prepared: Result<int32, ForwardError> =
		prepareFrame(forward, items, cameraValues, lights, fbWidth(), fbHeight(), scene.itemCulls);
	if (!prepared.ok) { stop(`the frame was refused, ${prepared.error.toString()}`); unreachable; }
	const t8: float64 = performance.now();
	beginScreenPass(CLEAR);
	drawToScreen(forward);
	endPass();
	const t9: float64 = performance.now();
	commit();
	const t10: float64 = performance.now();
	ringsMs.push(t1 - t0);
	sampleMs.push(t2 - t1);
	worldMs.push(t3 - t2);
	skinMs.push(t4 - t3);
	refreshMs.push(t5 - t4);
	lightsMs.push(t6 - t5);
	prepareMs.push(t8 - t7);
	drawMs.push(t9 - t8);
	commitMs.push(t10 - t9);
	cpuMs.push(t10 - t0);
	let stepped: float64 = 0.0;
	for (let step = 0; step < STEP_COUNT; step++) {
		stepMs[step].push(stepSpent(step));
		stepped = stepped + stepSpent(step);
	}
	otherMs.push(t8 - t7 - stepped);
}

setPresentMode(PresentMode.AutoNoVsync);
voidRunConfigured(WIDTH, HEIGHT, SAMPLES, 0, init, frame);
