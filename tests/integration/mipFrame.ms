import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { FilterMode, Wrap, RenderState } from "../../src/gpu/state";
import { Material, Phase, UniformBlock } from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addTexturedQuad } from "../../src/void3d/meshData";
import { TextureId, TextureUploadError } from "../../src/void3d/texture";
import { TextureMipFilter } from "../../src/void3d/textureMip";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, UNLIT_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, addTexture, reserveUniforms, writeUniforms,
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

// A 256 by 256 texture of one-texel checks, coloured above and white below, drawn at a quarter of
// its size. Its generated mips hold the mean of a check and black in decoded light, 188 encoded;
// VOID_MIP_OFF=1 draws it without mips, which must fail.
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const SIZE: int32 = 256;
const MEAN: int64 = 188;
const WORLD_PER_TEXEL: float32 = 0.02;
const HALF: float32 = 0.64;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const RED: uint32 = 0xFF0000FF;
const BLACK: uint32 = 0xFF000000;
const PALE: uint32 = 0xFFFFFFFF;
const FRAMES: int32 = 3;
const mipped: boolean = voidCaptureEnvInt("VOID_MIP_OFF", 0) == 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + UNLIT_MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL mip frame: stage ${stage}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function checks(): TextureId {
	let pixels: uint32[] = [];
	for (let y = 0; y < SIZE; y++) {
		for (let x = 0; x < SIZE; x++) {
			pixels.push((x + y) % 2 == 0 ? BLACK : y < SIZE / 2 ? RED : PALE);
		}
	}
	const uploaded: Result<TextureId, TextureUploadError> = addTexture(context, {
		pixels: pixels, width: SIZE, height: SIZE, filter: FilterMode.Linear, wrap: Wrap.Clamp,
		mipFilter: mipped ? TextureMipFilter.Linear : TextureMipFilter.None,
	});
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const key: ProgramKey = ProgramKey.of(Program.UnlitTextured);
	const values: Vec<float32> = [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		texture: checks(), uniforms: reserved.value,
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
	setAmbient(scene, vec3(0.5, 0.5, 0.5));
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

function checkAt(view: CameraView, up: float32, red: int64, others: int64): void {
	const at: Vec3 = view.project(vec3(0.1, up, 0.0), SCREEN, true);
	const rgb: int64 = voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
	const drawn: string = `r${(rgb >> 16) & 0xFF} g${(rgb >> 8) & 0xFF} b${rgb & 0xFF}`;
	console.log(`mip frame: ${drawn} at ${up}`);
	if (!near((rgb >> 16) & 0xFF, red) || !near((rgb >> 8) & 0xFF, others) ||
		!near(rgb & 0xFF, others)) {
		fail(`${drawn} at ${up}, not r${red} g${others} b${others}`);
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
	checkAt(view, 0.3, MEAN, 0);
	checkAt(view, -0.3, MEAN, MEAN);
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	console.log("PASS mip frame: a minified glTF-style texture draws its generated mips");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
