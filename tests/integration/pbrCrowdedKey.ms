import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, quatBetween } from "../../src/math/math3d";
import { RenderState, FilterMode, Wrap } from "../../src/gpu/state";
import { Material, Phase, UniformBlock, pbrBlock } from "../../src/void3d/material";
import { PbrResponseError } from "../../src/void3d/pbrResponse";
import { MeshData, MeshError, Rgba, addTexturedQuad, addTangents } from "../../src/void3d/meshData";
import { TextureData, TextureId, TextureUploadError } from "../../src/void3d/texture";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
	PBR_MATERIAL_UNIFORM_LENGTH, EMISSIVE_LENGTH, textureSlotMask, samplerSlotMask,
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
import { setCameraView, setCameraPosition, attachShadow } from "../../src/void3d/renderer";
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
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const HALF: float32 = 1.0;
const EYE: Vec3 = { x: 0.0, y: 4.0, z: 4.0 };
const SHADOW_SIZE: int32 = 512;
const RED: uint32 = 0xFF0000FF;
const FLAT_NORMAL: uint32 = 0xFFFF8080;
const PACKED: uint32 = 0xFF00FF00;
const FRAMES: int32 = 3;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + PBR_MATERIAL_UNIFORM_LENGTH + EMISSIVE_LENGTH + DIR_SHADOW_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
const shadow: DirShadowMap = makeShadow();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL crowded key: stage ${stage}: ${message}`);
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

function texture(pixels: Vec<uint32>): TextureId {
	const data: TextureData = {
		pixels: pixels, width: 1, height: 1, filter: FilterMode.Nearest, wrap: Wrap.Clamp,
	};
	const uploaded: Result<TextureId, TextureUploadError> = addTexture(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function popcount(mask: uint32): int32 {
	let count: int32 = 0;
	for (let i = 0; i < 32; i++) { count += ((mask >> (i as uint32)) & 1) as int32; }
	return count;
}

function material(): MaterialId {
	const key: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr().withEmissive()
		.withPbrMaps().withNormalMap().withShadowed();
	const resources: int32 = popcount(textureSlotMask(key)) + popcount(samplerSlotMask(key));
	if (resources <= 16) { fail(`the key binds ${resources} resources, not over 16`); }
	const values: Result<Vec<float32>, PbrResponseError> =
		pbrBlock(key, { metalness: 0.0, roughness: 1.0, occlusion: 1.0 });
	if (!values.ok) { unreachable; }
	let block: Vec<float32> = values.value;
	for (let i = 0; i < EMISSIVE_LENGTH; i++) { block.push(0.0); }
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, block.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, block).ok) { unreachable; }
	const white: TextureId = texture([0xFFFFFFFF]);
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		texture: texture([RED]),
		emissiveTexture: white,
		normalTexture: texture([FLAT_NORMAL]),
		metalRoughTexture: texture([PACKED]),
		occlusionTexture: white,
		uniforms: reserved.value,
	});
	if (added.ok) { return added.value; }
	fail(`the crowded material was refused: ${added.error.toString()}`);
	unreachable;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	let mesh: MeshData = MeshData.withUvs();
	const built: Result<int32, MeshError> = addTexturedQuad(
		mesh, vec3(-HALF, 0.0, HALF), vec3(HALF, 0.0, HALF), vec3(HALF, 0.0, -HALF),
		vec3(-HALF, 0.0, -HALF), vec3(0.0, 1.0, 0.0), WHITE,
	);
	if (!built.ok || !addTangents(mesh).ok) { unreachable; }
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
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(),
		rotation: quatBetween(vec3(0.0, 0.0, 1.0), vec3(0.0, -1.0, 0.0)),
	}, sun);
	setAmbient(scene, vec3(0.3, 0.3, 0.3));
	attachShadow(forward.core, shadow);
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.785398, nearPlane: 0.1, farPlane: 20.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false,
		},
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function check(view: CameraView): void {
	const at: Vec3 = view.project(vec3(0.0, 0.0, 0.0), SCREEN, true);
	const rgb: int64 = voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
	const red: int64 = (rgb >> 16) & 0xFF;
	const blue: int64 = rgb & 0xFF;
	console.log(`crowded key: red ${red}, blue ${blue}`);
	if (red < 40 || red <= 2 * blue) { fail("the quad did not draw its red base"); }
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (refresh(scene, items) != 1) { fail("the scene lost its mesh"); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	setCameraView(forward.core, view);
	setCameraPosition(forward.core, EYE);
	const drawn: Result<int32, ForwardError> =
		renderForward(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	check(view);
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	console.log("PASS crowded key");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
