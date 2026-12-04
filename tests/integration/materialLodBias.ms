import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { FilterMode, Wrap, RenderState } from "../../src/gpu/state";
import { Material, Phase, UniformBlock, appendLodBias } from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addTexturedQuad } from "../../src/void3d/meshData";
import { TextureId, TextureUploadError } from "../../src/void3d/texture";
import {
	TextureMipData, TextureMipError, TextureMipFilter, TextureMipLevel, TextureSampler2D,
} from "../../src/void3d/textureMip";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, UNLIT_MATERIAL_UNIFORM_LENGTH, LOD_BIAS_LENGTH,
	VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, addTextureMip, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightError,
	addMeshNode, setAmbient, refresh, collectLights,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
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

// VOID_LOD_LIT=1 draws a LitTextured biased program under full ambient light instead of the unlit one.
// A 64 by 64 texture whose seven mip levels are each a flat colour (level 0 red, 1 green,
// 2 blue, then yellow, magenta, cyan, white), drawn one texel per pixel: the sampled level is the
// material's mip bias, rounded, so a bias of 2 must show level 2's blue where a bias of 0 shows
// level 0's red.
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const SIZE: int32 = 64;
const LEVELS: int32 = 7;
const WORLD_PER_TEXEL: float32 = 0.02;
const HALF: float32 = 0.64;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const COLOURS: Vec<uint32> = [
	0xFF0000FF, 0xFF00FF00, 0xFFFF0000, 0xFF00FFFF, 0xFFFF00FF, 0xFFFFFF00, 0xFFFFFFFF,
];
const FRAMES: int32 = 3;
const lit: boolean = voidCaptureEnvInt("VOID_LOD_LIT", 0) != 0;
const bias: int32 = voidCaptureEnvInt("VOID_LOD_BIAS", 0);
const expected: int32 = voidCaptureEnvInt("VOID_LOD_EXPECT", bias);
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + UNLIT_MATERIAL_UNIFORM_LENGTH + LOD_BIAS_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL lod bias ${bias} lit ${lit}: stage ${stage}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function chain(): TextureId {
	let levels: Vec<TextureMipLevel> = [];
	let pixels: Vec<uint32> = [];
	let side: int32 = SIZE;
	for (let level = 0; level < LEVELS; level++) {
		levels.push({ width: side, height: side, pixelOffset: pixels.length as int32,
			pixelCount: side * side });
		for (let i = 0; i < side * side; i++) { pixels.push(COLOURS[level]); }
		side = side / 2;
	}
	const sampler: TextureSampler2D = {
		minFilter: FilterMode.Linear, magFilter: FilterMode.Linear,
		mipFilter: TextureMipFilter.Nearest, wrapU: Wrap.Clamp, wrapV: Wrap.Clamp,
		minLod: 0.0, maxLod: 6.0, maxAnisotropy: 1,
	};
	const data: Result<TextureMipData, TextureMipError> =
		TextureMipData.create(levels, pixels, sampler);
	if (!data.ok) { unreachable; }
	const uploaded: Result<TextureId, TextureUploadError> = addTextureMip(context, data.value);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const key: ProgramKey =
		ProgramKey.of(lit ? Program.LitTextured : Program.UnlitTextured).withLodBias();
	let values: Vec<float32> = [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	appendLodBias(values, key, bias as float32);
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		texture: chain(), uniforms: reserved.value,
	});
	if (!added.ok) { unreachable; }
	let mesh: MeshData = MeshData.withUvs();
	const built: Result<int32, MeshError> = addTexturedQuad(
		mesh, vec3(-HALF, -HALF, 0.0), vec3(HALF, -HALF, 0.0), vec3(HALF, HALF, 0.0),
		vec3(-HALF, HALF, 0.0), vec3(0.0, 0.0, 1.0), WHITE,
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> = addMeshNode(
		scene, scene.rootId(), Transform3D.identity(), uploaded.value, added.value,
	);
	if (!placed.ok) { unreachable; }
	setAmbient(scene, lit ? vec3(1.0, 1.0, 1.0) : vec3(0.5, 0.5, 0.5));
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0,
		nearPlane: 0.1, farPlane: 10.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false,
		},
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function near(drawn: int64, want: int64): boolean {
	return Math.abs((drawn - want) as int32) <= 8;
}

function check(view: CameraView): void {
	const at: Vec3 = view.project(vec3(0.0, 0.0, 0.0), SCREEN, true);
	const rgb: int64 = voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
	const word: int64 = COLOURS[expected] as int64;
	const red: int64 = word & 0xFF;
	const green: int64 = (word >> 8) & 0xFF;
	const blue: int64 = (word >> 16) & 0xFF;
	console.log(`lod bias ${bias} lit ${lit}: centre ${rgb}, level ${expected} is r${red} g${green} b${blue}`);
	if (!near((rgb >> 16) & 0xFF, red) || !near((rgb >> 8) & 0xFF, green) ||
		!near(rgb & 0xFF, blue)) {
		fail(`the centre drew ${rgb}, not level ${expected}`);
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (refresh(scene, items) != 1) { fail("the scene lost its mesh"); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	const drawn: Result<int32, ForwardError> =
		renderForward(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	check(view);
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	console.log(`PASS lod bias ${bias} lit ${lit}: the centre is mip level ${expected}'s colour`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
