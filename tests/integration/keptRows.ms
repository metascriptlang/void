import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, quatBetween, scaled, cross } from "../../src/math/math3d";
import { Material, MaterialKind, pbrBlock } from "../../src/void3d/material";
import { PbrResponseError } from "../../src/void3d/pbrResponse";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, PBR_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformBlock } from "../../src/void3d/material";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightKind, LightInstance, LightError,
	addMeshNode, addLightNode, setAmbient, refresh, collectLights, setLocal,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame,
} from "../../src/void3d/forwardRenderer";
import { setCameraPosition } from "../../src/void3d/renderer";
import { DOOR_STAT_BUFFER_BYTES, doorFrameStat } from "../../src/gpu/doorGpu.ms";
import { Feature, hasFeature } from "../../src/gpu/feature";
import {
	voidCaptureBackend, voidCaptureGrab, voidCaptureEnvInt, voidCaptureExit, voidCaptureSlotsDiffer,
	voidCaptureUniform,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const SIDE: int32 = 3;
const HALF: float32 = 0.5;
const EYE: Vec3 = { x: 0.0, y: 5.0, z: 5.0 };
const CUBES: int32 = SIDE * SIDE;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const control: boolean = voidCaptureEnvInt("VOID_KEPT_ROWS_CONTROL", 0) != 0;
const pbr: boolean = voidCaptureEnvInt("VOID_KEPT_ROWS_PBR", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + PBR_MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let cubes: Vec<NodeId3D> = [];
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;
let rowBytes: int64 = 0;

function fail(message: string): void {
	console.log(`FAIL kept rows: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function litMaterial(): MaterialId {
	const key: ProgramKey = pbr ? ProgramKey.of(Program.Lit).withPbr() : ProgramKey.of(Program.Lit);
	const values: Result<Vec<float32>, PbrResponseError> = pbr ?
		pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 }) :
		Result.ok([4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]);
	if (!values.ok) { unreachable; }
	const length: int32 = pbr ? PBR_MATERIAL_UNIFORM_LENGTH : MATERIAL_UNIFORM_LENGTH;
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, length);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values.value).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.ofKind(Program.Lit, MaterialKind.Opaque), program: key, uniforms: reserved.value,
	});
	if (added.ok) { return added.value; }
	console.log(`FAIL kept rows: the material was refused: ${added.error.toString()}`);
	voidCaptureExit(1);
	unreachable;
}

function cube(): MeshId {
	let data: MeshData = MeshData.empty();
	const axes: Vec<Vec3> = [
		vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0),
		vec3(-1.0, 0.0, 0.0), vec3(0.0, -1.0, 0.0), vec3(0.0, 0.0, -1.0),
	];
	for (const n of axes) {
		const u: Vec3 = n.y != 0.0 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
		const v: Vec3 = n.cross(u);
		const c: Vec3 = n.scaled(HALF);
		const built: Result<int32, MeshError> = addQuad(
			data, c - (u + v).scaled(HALF), c + (u - v).scaled(HALF),
			c + (u + v).scaled(HALF), c - (u - v).scaled(HALF), n, WHITE,
		);
		if (!built.ok) { unreachable; }
	}
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function placedAt(i: int32, shift: float32): Transform3D {
	const x: float32 = ((i % SIDE) - 1) as float32 * 1.6 + shift;
	const z: float32 = ((i / SIDE) - 1) as float32 * 1.6;
	const turn: Vec3 = vec3(1.0, (i as float32) * 0.3, 0.5).normalized();
	const scale: float32 = 0.6 + (i as float32) * 0.05;
	return {
		position: vec3(x, 0.0, z), rotation: quatBetween(vec3(0.0, 1.0, 0.0), turn),
		scale: vec3(scale, scale, scale),
	};
}

function init(): void {
	gfxSetup();
	const mesh: MeshId = cube();
	const material: MaterialId = litMaterial();
	for (let i = 0; i < CUBES; i++) {
		const added: Result<NodeId3D, SceneError> =
			addMeshNode(scene, scene.rootId(), placedAt(i, 0.0), mesh, material);
		if (!added.ok) { unreachable; }
		cubes.push(added.value);
	}
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0),
		radius: 0.0, power: 1.0, priority: 0,
	};
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(),
		rotation: quatBetween(vec3(0.0, 0.0, 1.0), vec3(-0.4, -1.0, -0.6).normalized()),
	}, sun);
	setAmbient(scene, vec3(0.2, 0.2, 0.2));
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.785398, orientation: null,
		nearPlane: 0.1, farPlane: 30.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.9 },
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (control && stage == 1) { setLocal(scene, cubes[4], placedAt(4, 0.7)); }
	if (refresh(scene, items) != CUBES) { fail(`the scene does not draw its ${CUBES} cubes`); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	viewOf().writeCameraBlock(cameraValues);
	setCameraPosition(forward.core, EYE);
	const kept: boolean = stage != 1;
	const drawn: Result<int32, ForwardError> = renderFrame(
		forward, items, cameraValues, lights, WIDTH, HEIGHT, kept ? scene.itemCulls : null,
	);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	const bytes: int64 = doorFrameStat(DOOR_STAT_BUFFER_BYTES) as int64;
	console.log(`kept rows: frame ${stage} ${kept ? "kept" : "staged"} bufferBytes ${bytes}`);
	const readable: boolean = voidCaptureBackend() != 0;
	if (readable) {
		if (voidCaptureGrab(stage == 0 ? 0 : 1) == 0) { fail("readback failed"); }
		if (stage == 0 && voidCaptureUniform(0) != 0) { fail("the kept frame drew nothing"); }
		if (stage > 0) {
			const differ: int32 = voidCaptureSlotsDiffer();
			if (differ != 0) { fail(`${differ} pixels differ from the kept frame 0`); }
		}
	}
	if (stage == 1) { rowBytes = bytes; }
	if (stage == 2 && hasFeature(Feature.VertexStorage) && bytes >= rowBytes) {
		fail(`the kept frame wrote ${bytes} buffer bytes, not fewer than the staged frame's ${rowBytes}`);
	}
	stage = stage + 1;
	if (stage < 3) { return; }
	if (failures > 0) { voidCaptureExit(1); }
	if (!readable) {
		console.log("kept rows: 3 frames rendered, no readback backend to read them");
		voidCaptureExit(3);
	}
	console.log("PASS kept rows: the kept-row frames match the staged-row frame pixel for pixel");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
