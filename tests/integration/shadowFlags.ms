// PENDING3D: readback-held-shadow-flags
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, quatBetween } from "../../src/math/math3d";
import { Material, MaterialKind, ShadowCasting, UniformBlock } from "../../src/void3d/material";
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
	addMeshNode, addLightNode, setAmbient, refresh, collectLights, setCastShadows,
	setReceiveShadows,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { attachShadow } from "../../src/void3d/renderer";
import {
	DirShadowMap, ShadowError, DIR_SHADOW_UNIFORM_LENGTH,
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

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const RED: Rgba = { red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const GROUND_HALF: float32 = 3.0;
const QUAD_HALF: float32 = 0.4;
const TO_LIGHT: Vec3 = { x: 1.0, y: 2.0, z: 0.0 };
const SHADOW_SIZE: int32 = 512;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_SHADOW_FLAGS_CONTROL", 0) != 0;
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
let failures: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL shadow flags: frame ${stage}: ${message}`);
	failures = failures + 1;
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

function receivingMaterial(): MaterialId {
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { unreachable; }
	const values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.ofKind(Program.Lit, MaterialKind.Opaque).withShadows(ShadowCasting.On, true),
		uniforms: reserved.value,
	});
	if (added.ok) { return added.value; }
	console.log(`FAIL shadow flags: the material was refused: ${added.error.toString()}`);
	voidCaptureExit(1);
	unreachable;
}

function horizontal(
	x: float32,
	y: float32,
	half: float32,
	color: Rgba,
	made: MaterialId,
): NodeId3D {
	let mesh: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addQuad(
		mesh, vec3(x - half, y, half), vec3(x + half, y, half), vec3(x + half, y, -half),
		vec3(x - half, y, -half), vec3(0.0, 1.0, 0.0), color,
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), Transform3D.identity(), uploaded.value, made);
	if (placed.ok) { return placed.value; }
	unreachable;
}

function init(): void {
	gfxSetup();
	const ground: MaterialId = receivingMaterial();
	const _ground: NodeId3D = horizontal(0.0, 0.0, GROUND_HALF, WHITE, ground);
	const shared: MaterialId = receivingMaterial();
	const castOff: NodeId3D = horizontal(-2.0, 1.0, QUAD_HALF, RED, shared);
	const _casting: NodeId3D = horizontal(-0.5, 1.0, QUAD_HALF, RED, shared);
	const _high: NodeId3D = horizontal(1.5, 1.5, QUAD_HALF, RED, shared);
	const receiveOff: NodeId3D = horizontal(1.25, 0.5, QUAD_HALF, WHITE, shared);
	if (!control) {
		setCastShadows(scene, castOff, false);
		setReceiveShadows(scene, receiveOff, false);
	}
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0),
		radius: 0.0, power: 1.0, priority: 0,
	};
	const front: Vec3 = vec3(0.0, 0.0, 0.0) - TO_LIGHT.normalized();
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(), rotation: quatBetween(vec3(0.0, 0.0, 1.0), front),
	}, sun);
	setAmbient(scene, vec3(0.3, 0.3, 0.3));
	attachShadow(forward.core, shadow);
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 4.0, 4.0), yaw: 0.0, pitch: 0.785398,
		nearPlane: 0.1, farPlane: 20.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false,
		},
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function rgbAt(view: CameraView, point: Vec3): int64 {
	const at: Vec3 = view.project(point, SCREEN, true);
	return voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
}

function green(rgb: int64): int64 {
	return (rgb >> 8) & 0xFF;
}

function check(view: CameraView): void {
	const open: int64 = rgbAt(view, vec3(2.5, 0.0, 0.0));
	const underCastOff: int64 = rgbAt(view, vec3(-2.5, 0.0, 0.0));
	const underCasting: int64 = rgbAt(view, vec3(-1.0, 0.0, 0.0));
	const platform: int64 = rgbAt(view, vec3(1.1, 0.5, 0.0));
	const casterTop: int64 = rgbAt(view, vec3(-2.0, 1.0, 0.0));
	console.log(`shadow flags: frame ${stage} open ${open}, under the cast-off node ` +
		`${underCastOff}, under the casting node ${underCasting}, receive-off platform ${platform}`);
	if (green(open) < 240) { fail(`the open ground drew ${open}, darker than full light`); }
	if (green(underCasting) > 100) {
		fail(`the node sharing the material cast no shadow: ${underCasting}`);
	}
	if (green(underCastOff) < 240) {
		fail(`the cast-off node still cast a shadow on the ground: ${underCastOff}`);
	}
	if (green(platform) < 240) {
		fail(`the receive-off node took the high node's shadow on its top: ${platform}`);
	}
	if ((casterTop >> 16) < 200 || green(casterTop) > 60) {
		fail(`the cast-off node did not draw its own colour: ${casterTop}`);
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (refresh(scene, items) != 5) { fail("the scene does not draw its five quads"); }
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
		console.log(`shadow flags: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS shadow flags: a node's cast and receive flags over a shared material");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
