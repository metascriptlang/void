// The line drawing over pbr surfaces: a turned cube on a floor, black under no light, so a frame is
// its lines alone, and each arrangement must leave the ones the lit programs leave, pixel for pixel:
// all pbr, a pbr cube on a lit floor, one whose morph the GPU moves. VOID_OUTLINE_PBR_OFF=1 keeps the
// pbr normals out of the frame; VOID_OUTLINE_PBR_HDR=1 draws through the HDR preset.
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Quat, Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { RenderState } from "../../src/gpu/state";
import { MeshData, Rgba, addQuad, stride, vertexCount } from "../../src/void3d/meshData";
import {
	Material, Phase, pbrBlock,
} from "../../src/void3d/material";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, PBR_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, storesMorphs,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MaterialId, MeshId, addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { MorphTarget, MorphData, create as createMorph } from "../../src/void3d/morphGeometry";
import {
	NodeId3D, Scene3D, Transform3D, addMeshNode, addMorphMeshNode, bindSceneMorph, collectLights, refresh,
	setAmbient, setVisible,
} from "../../src/void3d/scene";
import { MATERIAL_SOLID } from "../../src/void3d/materialBlock";
import { setCameraPosition } from "../../src/void3d/renderer";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import {
	ForwardRenderer, FORWARD_HDR_UNIFORM_LENGTH, FORWARD_OUTLINE_UNIFORM_LENGTH, renderFrame, setOutlineBlend, setOutlineSettings,
} from "../../src/void3d/forwardRenderer";
import { ForwardOutlineSettings } from "../../src/void3d/forwardOutline";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";
import { accepted } from "../harness/accepted";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

struct Stage {
	name: string;
	cube: int32;
	floor: int32;
}

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const DARK: Rgba = { red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0 };
const EYE: Vec3 = { x: 0.0, y: 2.0, z: 6.0 };
const TURN: Quat = { x: 0.0, y: 0.295520, z: 0.0, w: 0.955336 };
const FRAMES: int32 = 2;
const LIT: int32 = 0;
const PBR: int32 = 1;
const MORPHED: int32 = 2;
const STAGES: Vec<Stage> = [
	{ name: "lit", cube: LIT, floor: LIT },
	{ name: "pbr", cube: PBR, floor: PBR },
	{ name: "a pbr cube on a lit floor", cube: PBR, floor: LIT },
	{ name: "a morphed pbr cube on a pbr floor", cube: MORPHED, floor: PBR },
];
const hdr: boolean = voidCaptureEnvInt("VOID_OUTLINE_PBR_HDR", 0) != 0;
const off: boolean = voidCaptureEnvInt("VOID_OUTLINE_PBR_OFF", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_OUTLINE_UNIFORM_LENGTH + FORWARD_HDR_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH + PBR_MATERIAL_UNIFORM_LENGTH);
const scene: Scene3D = Scene3D.create(context);
let forward: ForwardRenderer | null = null;
let cubes: Vec<NodeId3D> = [];
let floors: Vec<NodeId3D> = [];
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let expected: Vec<int32> = new Array(WIDTH * HEIGHT);
let stage: int32 = 0;
let frames: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL outline over pbr: ${STAGES[stage].name}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made = hdr ? ForwardRenderer.createHdr(context, BLACK) : ForwardRenderer.create(context, BLACK);
	if (made.ok) { return made.value; }
	unreachable;
}

function cubeData(): MeshData {
	let data: MeshData = MeshData.empty();
	for (const n of [vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0),
		vec3(-1.0, 0.0, 0.0), vec3(0.0, -1.0, 0.0), vec3(0.0, 0.0, -1.0)]) {
		const u: Vec3 = n.y != 0.0 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
		const v: Vec3 = n.cross(u);
		if (!addQuad(data, n - u - v, n + u - v, n + u + v, n - u + v, n, DARK).ok) { unreachable; }
	}
	return data;
}

function uploaded(data: MeshData): MeshId {
	const mesh = addMeshData(context, data);
	if (mesh.ok) { return mesh.value; }
	unreachable;
}

function added(key: ProgramKey, values: Vec<float32>): MaterialId {
	const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!block.ok || !writeUniforms(context, block.value, values).ok) { unreachable; }
	const material = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque), uniforms: block.value,
	});
	if (material.ok) { return material.value; }
	unreachable;
}

function addPlain(ref into: Vec<NodeId3D>, at: Transform3D, mesh: MeshId, material: MaterialId): void {
	const node = addMeshNode(scene, scene.rootId(), at, mesh, material);
	if (!node.ok) { unreachable; }
	into.push(node.value);
}

// The same cube with its top pressed down, and the morph that lifts it back.
function addMorphedCube(at: Transform3D, material: MaterialId): void {
	let base: MeshData = cubeData();
	let sources: Vec<int32> = [];
	let lifted: MorphTarget = { positions: [], normals: [], tangents: [] };
	const step: int32 = base.stride();
	for (let vertex = 0; vertex < base.vertexCount(); vertex++) {
		const drop: float32 = base.vertices[vertex * step + 1] > 0.0 ? 0.5 : 0.0;
		base.vertices[vertex * step + 1] -= drop;
		for (const offset of [0.0 as float32, drop, 0.0 as float32]) { lifted.positions.push(offset); }
		sources.push(vertex);
	}
	const data = MorphData.createMorph([{
		base: base, sourceVertexCount: sources.length as int32, sourceVertices: sources, targets: [lifted],
	}], 1);
	if (!data.ok) { unreachable; }
	const morph = bindSceneMorph(data.value, [1.0]);
	if (!morph.ok) { unreachable; }
	const node = addMorphMeshNode(scene, scene.rootId(), at, uploaded(base.copy()), material, morph.value, 0);
	if (!node.ok) { unreachable; }
	cubes.push(node.value);
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const renderer: ForwardRenderer = makeForward();
	forward = renderer;
	const key: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const block = pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 });
	if (!block.ok) { unreachable; }
	const pbr: MaterialId = added(key, block.value);
	const lit: MaterialId =
		added(ProgramKey.of(Program.Lit), [0.0, 0.0, MATERIAL_SOLID, 0.0, 1.0, 1.0, 1.0, 1.0]);
	const turned: Transform3D = {
		...Transform3D.fromTranslation(vec3(0.0, 1.0, 0.0)), rotation: TURN,
	};
	const cube: MeshId = uploaded(cubeData());
	addPlain(cubes, turned, cube, lit);
	addPlain(cubes, turned, cube, pbr);
	addMorphedCube(turned, pbr);
	let floor: MeshData = MeshData.empty();
	if (!addQuad(floor, vec3(-3.0, 0.0, 2.0), vec3(3.0, 0.0, 2.0), vec3(3.0, 0.0, -2.0), vec3(-3.0, 0.0, -2.0),
		vec3(0.0, 1.0, 0.0), DARK).ok) { unreachable; }
	const ground: MeshId = uploaded(floor);
	addPlain(floors, Transform3D.identity(), ground, lit);
	addPlain(floors, Transform3D.identity(), ground, pbr);
	setAmbient(scene, vec3(0.0, 0.0, 0.0));
	setOutlineSettings(renderer, {
		...ForwardOutlineSettings.defaults(), color: { x: 0.0, y: 1.0, z: 0.0, w: 1.0 }, depthThreshold: 0.02,
	});
	setOutlineBlend(renderer, 1.0);
	const pass = renderer.outline;
	if (off && pass !== null) { pass.apartNormals = { draw: (_core, _items, _part): void => {} }; }
	show();
}

function show(): void {
	for (let i = 0; i < cubes.length; i++) { setVisible(scene, cubes[i], i == STAGES[stage].cube); }
	for (let i = 0; i < floors.length; i++) { setVisible(scene, floors[i], i == STAGES[stage].floor); }
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.25, nearPlane: 1.0, farPlane: 20.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.8 },
	};
	return accepted(camera.resolve(WIDTH, HEIGHT), "the camera");
}

function lineAt(x: int32, y: int32): int32 {
	return ((voidCapturePixel(0, x, y) >> 16) & 0xFF) as int32;
}

function check(): void {
	let lines: int32 = 0;
	let apart: int32 = 0;
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) {
			const line: int32 = lineAt(x, y);
			if (line > 128) { lines += 1; }
			if (stage == 0) { expected[y * WIDTH + x] = line; }
			if (Math.abs(line - expected[y * WIDTH + x]) > 1) { apart += 1; }
		}
	}
	console.log(`outline over pbr: ${STAGES[stage].name}: ${lines} line pixels, ${apart} apart`);
	if (lines < 500) { fail("the lines are missing"); }
	if (apart > 0) { fail("its lines are not the lit programs' own"); }
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (stage == MORPHED + 1 && !storesMorphs()) { console.log("outline over pbr: the CPU morphs here"); }
	const _drawn: int32 = refresh(scene, items);
	if (!collectLights(scene, lights).ok) { unreachable; }
	viewOf().writeCameraBlock(cameraValues);
	const renderer = forward;
	if (renderer === null) { unreachable; }
	setCameraPosition(renderer.core, EYE);
	const drawn = renderFrame(renderer, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`the frame was refused: ${drawn.error.toString()}`); }
	frames = frames + 1;
	if (frames < FRAMES) { return; }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	check();
	frames = 0;
	stage = stage + 1;
	if (stage < (STAGES.length as int32)) {
		show();
		return;
	}
	console.log("PASS outline over pbr: a pbr surface leaves the lines a lit one does");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
