import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, quatBetween, linearToSrgb } from "../../src/math/math3d";
import { RenderState, FilterMode, Wrap } from "../../src/gpu/state";
import { Material, Phase, UniformBlock, appendForwardSpecular } from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addTexturedQuad } from "../../src/void3d/meshData";
import { TextureData, TextureId, TextureUploadError } from "../../src/void3d/texture";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH, FORWARD_SPECULAR_LENGTH, MATERIAL_COLOR,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, addTexture, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightError, LightInstance, LightKind,
	addMeshNode, addLightNode, setAmbient, refresh, collectLights,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { setCameraPosition } from "../../src/void3d/renderer";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame as renderForward,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// Heaps' forward specular on the core's textured lit program: a white quad under one directional
// light of power SUN, its highlight read at two points against DirLight.hx's formula.
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const EYE: Vec3 = { x: 0.0, y: 0.0, z: 4.0 };
const TO_LIGHT: Vec3 = { x: 0.0, y: 0.15, z: 1.0 };
const NORMAL: Vec3 = { x: 0.0, y: 0.0, z: 1.0 };
const HALF: float32 = 1.0;
const SUN: float32 = 0.5;
const AMOUNT: float32 = 0.5;
const POWER: float32 = 8.0;
const POINTS: Vec3[] = [{ x: 0.5, y: 0.0, z: 0.0 }, { x: 0.0, y: -0.6, z: 0.0 }];
const TOLERANCE: int64 = 4;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_FORWARD_SPECULAR_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH + FORWARD_SPECULAR_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL forward specular: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function toByte(linear: float32): int64 {
	const encoded: float32 = linearToSrgb(Math.min(Math.max(linear, 0.0), 1.0) as float32);
	return Math.round(encoded * 255.0) as int64;
}

function reflected(incident: Vec3, normal: Vec3): Vec3 {
	return incident - normal.scaled(2.0 * normal.dot(incident));
}

// DirLight.hx calcLighting with enableSpecular, white light and surface, no ambient.
function expectedByte(at: Vec3): int64 {
	const toward: Vec3 = TO_LIGHT.normalized();
	const diffuse: float32 = Math.max(NORMAL.dot(toward), 0.0) as float32;
	const r: Vec3 = reflected(toward.scaled(-1.0), NORMAL).normalized();
	const view: Vec3 = (EYE - at).normalized();
	const shine: float32 = AMOUNT * (Math.pow(Math.max(r.dot(view), 0.0), POWER) as float32);
	return toByte(SUN * (diffuse + shine));
}

function white(): TextureId {
	const data: TextureData = {
		pixels: [0xFFFFFFFF], width: 1, height: 1, filter: FilterMode.Nearest, wrap: Wrap.Clamp,
	};
	const uploaded: Result<TextureId, TextureUploadError> = addTexture(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function material(): MaterialId {
	const plainKey: ProgramKey = ProgramKey.of(Program.LitTextured);
	const key: ProgramKey = control ? plainKey : plainKey.withForwardSpecular();
	let values: Vec<float32> = new Array(MATERIAL_UNIFORM_LENGTH);
	for (let i = 0; i < 4; i++) { values[MATERIAL_COLOR + i] = 1.0; }
	if (!control) { appendForwardSpecular(values, key, vec3(1.0, 1.0, 1.0), AMOUNT, POWER); }
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const made: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		texture: white(), uniforms: reserved.value,
	});
	if (made.ok) { return made.value; }
	console.log(`FAIL forward specular: the material was refused: ${made.error.toString()}`);
	voidCaptureExit(1);
	unreachable;
}

function init(): void {
	gfxSetup();
	let mesh: MeshData = MeshData.withUvs();
	const built: Result<int32, MeshError> = addTexturedQuad(
		mesh, vec3(-HALF, -HALF, 0.0), vec3(HALF, -HALF, 0.0), vec3(HALF, HALF, 0.0),
		vec3(-HALF, HALF, 0.0), NORMAL, WHITE,
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> = addMeshNode(
		scene, scene.rootId(), Transform3D.identity(), uploaded.value, material(),
	);
	if (!placed.ok) { unreachable; }
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0),
		radius: 0.0, power: SUN, priority: 0,
	};
	const front: Vec3 = vec3(0.0, 0.0, 0.0) - TO_LIGHT.normalized();
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(), rotation: quatBetween(vec3(0.0, 0.0, 1.0), front),
	}, sun);
	setAmbient(scene, vec3(0.0, 0.0, 0.0));
	setCameraPosition(forward.core, EYE);
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.0,
		nearPlane: 0.1, farPlane: 10.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false,
		},
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function apart(a: int64, b: int64): int64 {
	return a > b ? a - b : b - a;
}

function check(view: CameraView): void {
	for (const point of POINTS) {
		const at: Vec3 = view.project(point, SCREEN, true);
		const rgb: int64 = voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
		const want: int64 = expectedByte(point);
		console.log(`forward specular: frame ${stage} at ${point.x},${point.y} drew ${rgb}, ` +
			`the formula gives ${want} a channel`);
		if (apart((rgb >> 16) & 0xFF, want) > TOLERANCE || apart((rgb >> 8) & 0xFF, want) > TOLERANCE ||
			apart(rgb & 0xFF, want) > TOLERANCE) {
			fail(`the highlight at ${point.x},${point.y} is not the formula's`);
		}
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (refresh(scene, items) != 1) { fail("the scene does not draw its quad"); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	const drawn: Result<int32, ForwardError> =
		renderForward(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	const readable: boolean = voidCaptureBackend() != 0;
	if (readable) {
		if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
		check(view);
	}
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	if (failures > 0) { voidCaptureExit(1); }
	if (!readable) {
		console.log(`forward specular: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS forward specular: a directional light's highlight on the lit quad is " +
		"DirLight.hx's formula within 4 levels at two points");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
