import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, quatBetween } from "../../src/math/math3d";
import {
	Material, MaterialKind, ShadowCasting, ShadowCulling, UniformBlock,
} from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";
import {
	Program, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightKind, LightInstance, LightError,
	addMeshNode, addLightNode, setAmbient, refresh, collectLights,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { attachShadow } from "../../src/void3d/renderer";
import { CascadeConfig, CascadeError } from "../../src/void3d/cascades";
import {
	DirShadowMap, ShadowError, CascadeBoxNear, DIR_SHADOW_UNIFORM_LENGTH, castersClamp, setCascades,
} from "../../src/void3d/dirShadowMap";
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

// A sun with cascades whose first slice starts at the camera, 4 up from the ground; the caster
// is a quad 6 up, in front of that slice's light-space near side, so only a caster that draws
// clamped (or a box that reaches back to it) writes its depth into the first cascade's map.
// 0 is the device as it is; 1 turns clamping off and lets the box reach back to the caster (the
// path of a device without depth-clip-control); 2 turns clamping off and keeps the box at the
// slice's near side, so the caster is clipped and the ground under it stays lit.
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const GROUND_HALF: float32 = 4.0;
const CASTER_HALF: float32 = 0.5;
const CASTER_HEIGHT: float32 = 6.0;
const TO_LIGHT: Vec3 = { x: 0.25, y: 1.0, z: 0.0 };
const SHADOW_SIZE: int32 = 1024;
const FRAMES: int32 = 2;
const mode: int32 = voidCaptureEnvInt("VOID_CASCADE_CLAMP_MODE", 0);
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + DIR_SHADOW_UNIFORM_LENGTH + 2 * MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
const shadow: DirShadowMap = makeShadow();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL cascade clamp: mode ${mode} stage ${stage}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function makeShadow(): DirShadowMap {
	const made: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, SHADOW_SIZE);
	if (made.ok) { return made.value; }
	unreachable;
}

function material(cast: ShadowCasting): MaterialId {
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { unreachable; }
	const values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const base = Material.ofKind(Program.Lit, MaterialKind.Opaque).withShadows(cast, true)
		.withShadowCulling(ShadowCulling.Main);
	const added: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...base, uniforms: reserved.value });
	if (added.ok) { return added.value; }
	fail(`a material was refused: ${added.error.toString()}`);
	unreachable;
}

function horizontal(half: float32, y: float32, made: MaterialId): void {
	let mesh: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addQuad(
		mesh, vec3(-half, y, half), vec3(half, y, half), vec3(half, y, -half),
		vec3(-half, y, -half), vec3(0.0, 1.0, 0.0), WHITE,
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), Transform3D.identity(), uploaded.value, made);
	if (!placed.ok) { unreachable; }
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	if (mode < 0 || mode > 2) { fail("unknown mode"); }
	gfxSetup();
	horizontal(GROUND_HALF, 0.0, material(ShadowCasting.Off));
	horizontal(CASTER_HALF, CASTER_HEIGHT, material(ShadowCasting.Only));
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0),
		radius: 0.0, power: 1.0, priority: 0,
	};
	const front: Vec3 = vec3(0.0, 0.0, 0.0) - TO_LIGHT.normalized();
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(), rotation: quatBetween(vec3(0.0, 0.0, 1.0), front),
	}, sun);
	setAmbient(scene, vec3(0.3, 0.3, 0.3));
	const config: CascadeConfig = { bounds: [8.0, 20.0], overlap: 0.0, minimumDistance: 0.1 };
	const cascaded: Result<int32, CascadeError> = shadow.setCascades(config);
	if (!cascaded.ok) { fail(`the cascades were refused: ${cascaded.error.toString()}`); }
	if (mode > 0) { shadow.clampCasters = false; }
	shadow.boxNear = mode == 1 ? CascadeBoxNear.Casters :
		mode == 2 ? CascadeBoxNear.Slice : CascadeBoxNear.Auto;
	attachShadow(forward.core, shadow);
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 4.0, 4.0), yaw: 0.0, pitch: 0.785398,
		nearPlane: 0.1, farPlane: 20.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.6 },
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function greenAt(view: CameraView, point: Vec3): int64 {
	const at: Vec3 = view.project(point, SCREEN, true);
	return (voidCapturePixel(0, at.x as int32, at.y as int32) >> 16) & 0xFF;
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (refresh(scene, items) != 2) { fail("the scene lost its expected meshes"); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	const drawn: Result<int32, ForwardError> =
		renderForward(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	const shift: float32 = CASTER_HEIGHT * TO_LIGHT.x / TO_LIGHT.y;
	const under: int64 = greenAt(view, vec3(-shift, 0.0, 0.0));
	const open: int64 = greenAt(view, vec3(1.5, 0.0, 0.0));
	console.log(`cascade clamp: mode ${mode} clamp ${castersClamp(shadow)}, under ${under}, open ${open}`);
	if (open < 240) { fail(`the open ground drew ${open}, darker than full light`); }
	if (under > 100) { fail(`no shadow under the caster: ${under} against the open ground's ${open}`); }
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	console.log(`PASS cascade clamp: mode ${mode}`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
