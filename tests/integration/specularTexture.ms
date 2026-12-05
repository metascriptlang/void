import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, quatBetween, linearToSrgb } from "../../src/math/math3d";
import { RenderState, FilterMode, Wrap } from "../../src/gpu/state";
import { makeImage, makeSampler, makeTextureView } from "../../src/gpu/door";
import { Material, Phase, UniformBlock, pbrBlock } from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addTexturedQuad } from "../../src/void3d/meshData";
import { TextureData, TextureId, TextureUploadError } from "../../src/void3d/texture";
import {
	PbrResponseError, PbrSurface, pbrDielectricF0,
} from "../../src/void3d/pbrResponse";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
	PBR_MATERIAL_UNIFORM_LENGTH, PBR_SPECULAR, PBR_REFLECTANCE,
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

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const BLACK: Rgba = { red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const EYE: Vec3 = { x: 0.0, y: 0.0, z: 4.0 };
const TO_LIGHT: Vec3 = { x: 0.0, y: 0.15, z: 1.0 };
const HALF: float32 = 1.0;
const ROUGHNESS: float32 = 0.5;
const DARK_AT: Vec3 = { x: -0.5, y: 0.0, z: 0.0 };
const LIT_AT: Vec3 = { x: 0.5, y: 0.0, z: 0.0 };
const PBR_TOLERANCE: int64 = 4;
const DISTINCT: int64 = 12;
const DARK_MAX: int64 = 3;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_SPECULAR_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + PBR_MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
const litBytes: Vec3 = expectedBytes(LIT_AT);
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL specular texture: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function stop(message: string): void {
	console.log(`FAIL specular texture: ${message}`);
	voidCaptureExit(1);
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

function expectedBytes(at: Vec3): Vec3 {
	const surface: PbrSurface = {
		linearAlbedo: vec3(0.0, 0.0, 0.0),
		properties: { metalness: 0.0, roughness: ROUGHNESS, occlusion: 1.0 },
		dielectricF0: pbrDielectricF0(vec3(1.0, 1.0, 1.0), 1.0),
	};
	const lit: Result<Vec3, PbrResponseError> = surface.direct({
		normal: vec3(0.0, 0.0, 1.0), view: EYE - at, light: TO_LIGHT,
		radiance: vec3(1.0, 1.0, 1.0), shadow: 1.0, directOcclusionFactor: 0.0,
	});
	if (!lit.ok) { stop(`the pbr oracle refused: ${lit.error.toString()}`); }
	if (!lit.ok) { unreachable; }
	return vec3(toByte(lit.value.x) as float32, toByte(lit.value.y) as float32,
		toByte(lit.value.z) as float32);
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
	const key: ProgramKey = control ? ProgramKey.of(Program.LitTextured).withPbr() :
		ProgramKey.of(Program.LitTextured).withPbr().withSpecularTexture();
	const block: Result<Vec<float32>, PbrResponseError> =
		pbrBlock(key, { metalness: 0.0, roughness: ROUGHNESS, occlusion: 1.0 });
	if (!block.ok) { unreachable; }
	let values: Vec<float32> = block.value;
	values[PBR_SPECULAR] = 1.0;
	values[PBR_SPECULAR + 1] = 1.0;
	values[PBR_SPECULAR + 2] = 1.0;
	values[PBR_REFLECTANCE] = 1.0;
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const plain: Material = {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		texture: white(), uniforms: reserved.value,
	};
	const halves: uint32[] = [0xFF000000, 0xFFFFFFFF];
	const made: Result<MaterialId, MaterialError> = addMaterial(context, control ? plain : {
		...plain,
		texture15: makeTextureView(makeImage(halves, 2, 1)),
		sampler8: makeSampler(FilterMode.Nearest, Wrap.Clamp),
	});
	if (made.ok) { return made.value; }
	stop(`the material was refused: ${made.error.toString()}`);
	unreachable;
}

function init(): void {
	console.log(`specular texture: expected highlight ${litBytes.x} ${litBytes.y} ${litBytes.z}`);
	gfxSetup();
	let mesh: MeshData = MeshData.withUvs();
	const built: Result<int32, MeshError> = addTexturedQuad(
		mesh, vec3(-HALF, -HALF, 0.0), vec3(HALF, -HALF, 0.0), vec3(HALF, HALF, 0.0),
		vec3(-HALF, HALF, 0.0), vec3(0.0, 0.0, 1.0), BLACK,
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
		radius: 0.0, power: 1.0, priority: 0,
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

function rgbAt(view: CameraView, point: Vec3): int64 {
	const at: Vec3 = view.project(point, SCREEN, true);
	return voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
}

function apart(a: int64, b: int64): int64 {
	return a > b ? a - b : b - a;
}

function channelsWithin(rgb: int64, red: int64, green: int64, blue: int64, by: int64): boolean {
	return apart((rgb >> 16) & 0xFF, red) <= by && apart((rgb >> 8) & 0xFF, green) <= by &&
		apart(rgb & 0xFF, blue) <= by;
}

function check(view: CameraView): void {
	const dark: int64 = rgbAt(view, DARK_AT);
	const lit: int64 = rgbAt(view, LIT_AT);
	console.log(`specular texture: frame ${stage} black half ${dark}, white half ${lit}`);
	if (!channelsWithin(lit, litBytes.x as int64, litBytes.y as int64, litBytes.z as int64,
		PBR_TOLERANCE)) {
		fail(`the white half drew ${lit}, not the oracle's highlight`);
	}
	if (!channelsWithin(dark, 0, 0, 0, DARK_MAX)) {
		fail(`the black half drew ${dark}, not an unlit black`);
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
		console.log(`specular texture: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS specular texture: the highlight is the oracle's where the texel is white " +
		"and gone where it is black");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
