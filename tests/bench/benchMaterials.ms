// Void's counterpart of Bevy's many_materials stress test at 2bddbdfd7 (docs/VOID3D.md "Bevy
// comparison bench", row 3): a GRID x GRID grid of unit cubes sharing one mesh, each with its own
// StandardMaterial whose base colour is written every frame, under a sun with Bevy's default four
// cascades. BENCH_MATERIALS_GRID is many_materials' --grid-size; _SECONDS, _SAMPLES, _PHASES and
// _GPU are benchFoxes' settings.

import { env, exit } from "std/process";
import { FrameTimeLog, positiveEnv, startFrameTimeLog, tick, lastFrameSeconds } from "./frameTimeLog";
import { startGpuPasses, readGpuPasses, printGpuPasses } from "./gpuPasses";
import { WHITE, cubesCamera, cuboidData, lookingAt } from "./cubesLayout";
import { Quat, Vec3, Vec4, vec3, hslToRgb, quatBetween } from "../../src/math/math3d";
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import {
	DOOR_STAT_DRAWS, DOOR_STAT_BUFFER_BYTES, DOOR_STAT_UNIFORM_APPLIES, DOOR_STAT_UNIFORM_RING_BYTES,
	doorFrameStat,
} from "../../src/gpu/doorGpu.ms";
import { PresentMode, setPresentMode } from "../../src/host/window";
import { RenderState } from "../../src/gpu/state";
import { Material, Phase, ShadowCasting, UniformBlock, pbrBlock } from "../../src/void3d/material";
import { PbrResponseError } from "../../src/void3d/pbrResponse";
import {
	Program, ProgramKey, MATERIAL_COLOR, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import { CameraView } from "../../src/void3d/camera";
import { attachShadow, setCameraPosition, setCameraView } from "../../src/void3d/renderer";
import { CascadeError, cascadeBounds } from "../../src/void3d/cascades";
import {
	DirShadowMap, ShadowError, DIR_SHADOW_UNIFORM_LENGTH, create, setCascades,
} from "../../src/void3d/dirShadowMap";
import {
	Scene3D, NodeId3D, SceneError, Transform3D, LightInstance, LightKind, LightError,
	addMeshNode, addLightNode, refresh, collectLights, setAmbient,
} from "../../src/void3d/scene";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, prepareFrame, drawToScreen,
} from "../../src/void3d/forwardRenderer";
import { endPass, commit } from "../../src/gpu/door";
import { beginScreenPass } from "../../src/gpu/target";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 1920;
const HEIGHT: int32 = 1080;
const SAMPLES: int32 = positiveEnv("BENCH_MATERIALS_SAMPLES", 4);
const GRID: int32 = positiveEnv("BENCH_MATERIALS_GRID", 10);
const PHASES: boolean = env.get("BENCH_MATERIALS_PHASES") == "1";
const GPU: boolean = env.get("BENCH_MATERIALS_GPU") == "1";
const SHADOW_MAP_SIZE: int32 = 2048;
const CLEAR: Vec4 = { x: 43.0 / 255.0, y: 44.0 / 255.0, z: 47.0 / 255.0, w: 1.0 };
const EXPOSURE: float64 = Math.pow(2.0, -9.7) / 1.2;
const SUN_POWER: float32 = (3000.0 * EXPOSURE) as float32;
const AMBIENT: float32 = (80.0 * EXPOSURE) as float32;
const SIDE: float32 = GRID as float32;
const EYE: Vec3 = vec3(SIDE * 1.25, SIDE + 1.0, SIDE * 1.25);
const TARGET: Vec3 = vec3(0.0, SIDE * -1.1 + 1.0, 0.0);
const PHASE_NAMES: Vec<string> = [
	"colours", "refresh", "prepareFrame", "drawToScreen", "commit", "cpuFrame",
];

let context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + DIR_SHADOW_UNIFORM_LENGTH + GRID * GRID * PBR_MATERIAL_UNIFORM_LENGTH,
);
let forward: ForwardRenderer = makeForward();
let shadow: DirShadowMap = makeShadow();
let scene: Scene3D = Scene3D.create(context);
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let frameLog: FrameTimeLog = startFrameTimeLog(1);
let blocks: Vec<UniformBlock> = [];
let values: Vec<float32> = [];
let elapsed: float64 = 0.0;
let phaseMs: Vec<Vec<float64>> = [];

function stop(message: string): void {
	console.log(`benchMaterials: ${message}`);
	unreachable;
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, CLEAR);
	if (made.ok) { return made.value; }
	unreachable;
}

function makeShadow(): DirShadowMap {
	const made: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, SHADOW_MAP_SIZE);
	if (made.ok) { return made.value; }
	unreachable;
}

function median(samples: Readonly<Span<float64>>): float64 {
	let sorted: Vec<float64> = [...samples];
	sorted.sortBy((a: float64, b: float64): number => a - b);
	return sorted[(sorted.length as int32) / 2];
}

function unitCube(): MeshId {
	const uploaded: Result<MeshId, MeshUploadError> =
		addMeshData(context, cuboidData(vec3(0.5, 0.5, 0.5), WHITE));
	if (uploaded.ok) { return uploaded.value; }
	stop(`the cube was not uploaded, ${uploaded.error.toString()}`);
	unreachable;
}

function ownMaterial(key: ProgramKey): MaterialId {
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { stop(`a material's uniforms were refused, ${reserved.error.toString()}`); unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { stop("a material's block was not written"); }
	blocks.push(reserved.value);
	const keyed: Material = {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque), uniforms: reserved.value,
	};
	const added: Result<MaterialId, MaterialError> =
		addMaterial(context, keyed.withShadows(ShadowCasting.On, true));
	if (added.ok) { return added.value; }
	stop(`a material was refused, ${added.error.toString()}`);
	unreachable;
}

// Quat::from_euler(EulerRot::ZYX, 0.0, 1.0, -PI / 4.) turning Bevy's -z light direction; Void's
// light travels along its +z.
function sunRotation(): Quat {
	const down: float64 = Math.SQRT1_2;
	return quatBetween(vec3(0.0, 0.0, 1.0), vec3(
		(-down * Math.sin(1.0)) as float32, -down as float32, (-down * Math.cos(1.0)) as float32,
	).normalized());
}

function init(): void {
	gfxSetup();
	if (GPU) { startGpuPasses("materials"); }
	const key: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const block: Result<Vec<float32>, PbrResponseError> =
		pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 });
	if (!block.ok) { stop(`the pbr block was refused, ${block.error.toString()}`); unreachable; }
	values = block.value;
	const cube: MeshId = unitCube();
	for (let x = 0; x < GRID; x++) {
		for (let z = 0; z < GRID; z++) {
			const added: Result<NodeId3D, SceneError> = addMeshNode(scene, scene.rootId(), {
				...Transform3D.identity(), position: vec3(x as float32, 0.0, z as float32),
			}, cube, ownMaterial(key));
			if (!added.ok) { stop(`a cube was refused, ${added.error.toString()}`); unreachable; }
		}
	}
	const cascaded: Result<int32, CascadeError> = shadow.setCascades({
		bounds: cascadeBounds(4, 10.0, 150.0), overlap: 0.2, minimumDistance: 0.1,
	});
	if (!cascaded.ok) { stop(`the cascades were refused, ${cascaded.error.toString()}`); unreachable; }
	attachShadow(forward.core, shadow);
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0), radius: 0.0, power: SUN_POWER, priority: 0,
	};
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(), rotation: sunRotation(),
	}, sun);
	setAmbient(scene, vec3(AMBIENT, AMBIENT, AMBIENT));
	console.log(`materials.count ${blocks.length} grid ${GRID}x${GRID} cascades ${cascaded.value}`);
	for (const _name of PHASE_NAMES) { phaseMs.push([]); }
	frameLog = startFrameTimeLog(positiveEnv("BENCH_MATERIALS_SECONDS", 30));
}

// animate_materials: hue ((i * 2.345 + elapsed) * 100) % 360 degrees, full saturation, half lightness.
function animateMaterials(): void {
	for (let i = 0; i < (blocks.length as int32); i++) {
		const degrees: float64 = ((i as float64) * 2.345 + elapsed) * 100.0 % 360.0;
		const colour: Vec3 = hslToRgb((degrees * Math.PI / 180.0) as float32);
		values[MATERIAL_COLOR] = colour.x;
		values[MATERIAL_COLOR + 1] = colour.y;
		values[MATERIAL_COLOR + 2] = colour.z;
		if (!writeUniforms(context, blocks[i], values).ok) { stop(`colour ${i} was not written`); }
	}
}

function printPhases(): void {
	console.log(`materials.framebuffer ${fbWidth()}x${fbHeight()} requested ${WIDTH}x${HEIGHT}`);
	for (let phase = 0; phase < (PHASE_NAMES.length as int32); phase++) {
		console.log(`materials.phase ${PHASE_NAMES[phase]} ${median(phaseMs[phase])} ms`);
	}
	console.log(
		`materials.door draws ${doorFrameStat(DOOR_STAT_DRAWS)} bufferBytes ` +
		`${doorFrameStat(DOOR_STAT_BUFFER_BYTES)} uniformApplies ${doorFrameStat(DOOR_STAT_UNIFORM_APPLIES)} ` +
		`uniformRingBytes ${doorFrameStat(DOOR_STAT_UNIFORM_RING_BYTES)}`,
	);
}

function frame(): void {
	if (GPU) { readGpuPasses(); }
	if (tick(frameLog, performance.now())) {
		console.log(`materials.frames ${frameLog.frames}`);
		if (GPU) { printGpuPasses("materials"); }
		if (PHASES) { printPhases(); }
		exit(0);
	}
	elapsed = elapsed + lastFrameSeconds(frameLog);
	let marks: Vec<float64> = [performance.now()];
	animateMaterials();
	marks.push(performance.now());
	const _drawn: int32 = refresh(scene, items);
	const lit: Result<int32, LightError> = collectLights(scene, lights);
	if (!lit.ok) { stop(`a light was refused, ${lit.error.toString()}`); unreachable; }
	const view: CameraView = cubesCamera(lookingAt(EYE, TARGET), EYE, fbWidth(), fbHeight());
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
