import { gfxSetup } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { FilterMode, Wrap, RenderState } from "../../src/gpu/state";
import { Material, Phase } from "../../src/void3d/material";
import { MeshData, Rgba, addTexturedQuad } from "../../src/void3d/meshData";
import { TextureId } from "../../src/void3d/texture";
import { TextureMipData, TextureMipFilter, TextureMipLevel, create } from "../../src/void3d/textureMip";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, UNLIT_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, addMeshData, addMaterial, addTextureMip, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import {
	Scene3D, Transform3D, addMeshNode, setAmbient, refresh, collectLights,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import {
	ForwardRenderer, FORWARD_UNIFORM_LENGTH, renderFrame,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// A 256 by 256 texture of upright lines, two texels black and two white, drawn a texel to a pixel
// across and 16 texels to a pixel up and down. One sample takes the level that suits the height,
// where the lines are one grey; 16 along the height keep them. VOID_ANISOTROPY=1 must fail.
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const SIZE: int32 = 256;
const LEVELS: int32 = 9;
const WORLD_PER_TEXEL: float32 = 0.01;
const WIDE: float32 = 1.28;
const TALL: float32 = 0.08;
const BLACK: uint32 = 0xFF000000;
const PALE: uint32 = 0xFFFFFFFF;
const GREY: uint32 = 0xFFBCBCBC;
const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const LEAST_CONTRAST: int64 = 150;
const samples: int32 = voidCaptureEnvInt("VOID_ANISOTROPY", 16);
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + UNLIT_MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);

function fail(message: string): void {
	console.log(`FAIL anisotropy: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made = ForwardRenderer.create(context, CLEAR);
	if (made.ok) { return made.value; }
	unreachable;
}

function lines(): TextureId {
	let levels: Vec<TextureMipLevel> = [];
	let pixels: Vec<uint32> = [];
	for (let level = 0; level < LEVELS; level++) {
		const side: int32 = SIZE >> level;
		levels.push({
			width: side, height: side, pixelOffset: pixels.length as int32, pixelCount: side * side,
		});
		for (let at = 0; at < side * side; at++) {
			const texel: int32 = (at % side) << level;
			pixels.push(level > 1 ? GREY : (texel % 4 < 2 ? BLACK : PALE));
		}
	}
	const chain = TextureMipData.create(levels, pixels, {
		minFilter: FilterMode.Linear, magFilter: FilterMode.Linear,
		mipFilter: TextureMipFilter.Linear, wrapU: Wrap.Clamp, wrapV: Wrap.Clamp, minLod: 0.0,
		maxLod: (LEVELS - 1) as float32, maxAnisotropy: samples,
	});
	if (!chain.ok) { fail(`chain ${chain.error.toString()}`); unreachable; }
	const uploaded = addTextureMip(context, chain.value);
	if (!uploaded.ok) { fail(`texture ${uploaded.error.toString()}`); unreachable; }
	return uploaded.value;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const values: Vec<float32> = [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	const reserved = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const added = addMaterial(context, {
		...Material.keyed(
			ProgramKey.of(Program.UnlitTextured), RenderState.defaults(), Phase.Opaque),
		texture: lines(), uniforms: reserved.value,
	});
	if (!added.ok) { unreachable; }
	let mesh: MeshData = MeshData.withUvs();
	if (!addTexturedQuad(
		mesh, vec3(-WIDE, -TALL, 0.0), vec3(WIDE, -TALL, 0.0), vec3(WIDE, TALL, 0.0),
		vec3(-WIDE, TALL, 0.0), vec3(0.0, 0.0, 1.0), WHITE,
	).ok) { unreachable; }
	const uploaded = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	if (!addMeshNode(
		scene, scene.rootId(), Transform3D.identity(), uploaded.value, added.value,
	).ok) { unreachable; }
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 10.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false,
		},
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function frame(): void {
	if (refresh(scene, items) != 1) { fail("the scene lost its mesh"); }
	if (!collectLights(scene, lights).ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	const middle: Vec3 = view.project(vec3(0.0, 0.0, 0.0), SCREEN, true);
	let least: int64 = 255;
	let most: int64 = 0;
	for (let x = -8; x < 8; x++) {
		const green: int64 = (voidCapturePixel(0, (middle.x as int32) + x, middle.y as int32) >> 16) & 255;
		least = green < least ? green : least;
		most = green > most ? green : most;
	}
	if (most - least < LEAST_CONTRAST) {
		fail(`the lines run from ${least} to ${most} at ${samples} samples, blurred together`);
	}
	console.log(`PASS anisotropy: the lines run from ${least} to ${most} at ${samples} samples`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
