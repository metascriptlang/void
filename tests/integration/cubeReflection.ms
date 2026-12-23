import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { RenderState, FilterMode, Wrap } from "../../src/gpu/state";
import { makeCubeImage, makeSampler, makeTextureView } from "../../src/gpu/door";
import { Material, Phase, UniformBlock, pbrBlock } from "../../src/void3d/material";
import { TextureData, TextureId, TextureUploadError } from "../../src/void3d/texture";
import {
	MeshData, MeshError, Rgba, addQuad, addTexturedQuad, withUvs,
} from "../../src/void3d/meshData";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH, PBR_MATERIAL_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, addTexture, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, addMeshNode, setAmbient, refresh, collectLights,
	LightError,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { setCameraPosition } from "../../src/void3d/renderer";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame as renderForward,
} from "../../src/void3d/forwardRenderer";
import {
	PixelArtRenderer, PixelArtError, PixelArtSettings, PixelArtLook, PIXEL_ART_UNIFORM_LENGTH,
	renderFrame as renderPixelArt,
} from "../../src/void3d/pixelArtRenderer";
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
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const EYE: Vec3 = { x: 0.0, y: 0.0, z: 4.0 };
const HALF: float32 = 0.4;
// Two columns a key, the cube along the normal and along the reflected view. Below each stands what
// it must equal, the same program over the face's colour, at -ROW because a pbr surface shades by
// its angle to the eye and the two rows see the eye at one angle.
const COLUMNS: float32[] = [-2.6, -1.56, -0.52, 0.52, 1.56, 2.6];
const ROW: float32 = 1.0;
const BASE: Vec3 = { x: 0.8, y: 0.6, z: 0.9 };
// +X, which the normal looks at, and -Z, which the reflected view does.
const FACES: Vec3[] = [
	{ x: 128.0 / 255.0, y: 64.0 / 255.0, z: 32.0 / 255.0 },
	{ x: 32.0 / 255.0, y: 128.0 / 255.0, z: 1.0 },
];
const FACE_TEXELS: uint32[] = [0xFF204080, 0xFFFF8020];
const TOLERANCE: int64 = 3;
const DISTINCT: int64 = 12;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_CUBE_CONTROL", 0) != 0;
const pixelArt: boolean = voidCaptureEnvInt("VOID_CUBE_PIXEL_ART", 0) != 0;
// The pixel-art preset draws no pbr.
const KEYS: ProgramKey[] = [
	ProgramKey.of(Program.Lit),
	pixelArt ? ProgramKey.of(Program.LitTextured) : ProgramKey.of(Program.LitTextured).withPbr(),
	ProgramKey.of(Program.UnlitTextured),
];
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + PIXEL_ART_UNIFORM_LENGTH + 12 * PBR_MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
const preset: PixelArtRenderer = makePreset();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;

function fail(message: string): void {
	const presetName: string = pixelArt ? "pixel-art" : "forward";
	console.log(`FAIL cube reflection: ${presetName}: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function stop(message: string): void {
	console.log(`FAIL cube reflection: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function makePreset(): PixelArtRenderer {
	const settings: PixelArtSettings = {
		...PixelArtSettings.full(), lowResShortSide: HEIGHT, postPass: false,
	};
	const look: PixelArtLook = {
		background: GREY,
		outline: {
			depthThreshold: 0.006, normalThreshold: 0.6, depthShade: 0.55, normalShade: 1.35,
		},
		fog: { start: 0.0, end: 1.0, strength: 0.0, color: GREY },
		saturation: 0.0,
	};
	const made: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.create(context, settings, look);
	if (made.ok) { return made.value; }
	unreachable;
}

function blockOf(key: ProgramKey): Vec<float32> {
	if (!key.pbr) { return [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]; }
	const block = pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 });
	if (block.ok) { return block.value; }
	unreachable;
}

function texelTexture(texel: uint32): TextureId {
	const data: TextureData = {
		pixels: [texel], width: 1, height: 1, filter: FilterMode.Nearest, wrap: Wrap.Clamp,
	};
	const uploaded: Result<TextureId, TextureUploadError> = addTexture(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function added(key: ProgramKey, texture: TextureId, cube: uint32, sampler: uint32): MaterialId {
	const values: Vec<float32> = blockOf(key);
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	let material: Material = {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque), uniforms: reserved.value,
	};
	if (key.program != Program.Lit) { material.texture = texture; }
	if (key.cubeMap) {
		material.texture15 = cube;
		material.sampler8 = sampler;
	}
	const made: Result<MaterialId, MaterialError> = addMaterial(context, material);
	if (made.ok) { return made.value; }
	stop(`a material was refused: ${made.error.toString()}`);
	unreachable;
}

function rgba(color: Vec3): Rgba {
	return { red: color.x, green: color.y, blue: color.z, alpha: 1.0 };
}

function times(face: Vec3): Vec3 {
	return vec3(BASE.x * face.x, BASE.y * face.y, BASE.z * face.z);
}

function facing(at: Vec3, color: Vec3, textured: boolean, made: MaterialId): void {
	let mesh: MeshData = textured ? MeshData.withUvs() : MeshData.empty();
	const a: Vec3 = vec3(-HALF, -HALF, 0.0);
	const b: Vec3 = vec3(HALF, -HALF, 0.0);
	const c: Vec3 = vec3(HALF, HALF, 0.0);
	const d: Vec3 = vec3(-HALF, HALF, 0.0);
	const normal: Vec3 = vec3(1.0, 0.0, 0.0);
	const built: Result<int32, MeshError> = textured
		? addTexturedQuad(mesh, a, b, c, d, normal, rgba(color))
		: addQuad(mesh, a, b, c, d, normal, rgba(color));
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), Transform3D.fromTranslation(at), uploaded.value, made);
	if (!placed.ok) { unreachable; }
}

function init(): void {
	gfxSetup();
	const other: uint32 = 0xFF404040;
	const faces: uint32[] = [FACE_TEXELS[0], other, other, other, other, FACE_TEXELS[1]];
	const cube: uint32 = makeTextureView(makeCubeImage(faces, 1));
	const sampler: uint32 = makeSampler(FilterMode.Nearest, Wrap.Clamp);
	const white: TextureId = texelTexture(0xFFFFFFFF);
	const colored: TextureId[] = [texelTexture(FACE_TEXELS[0]), texelTexture(FACE_TEXELS[1])];
	for (let k = 0; k < KEYS.length; k++) {
		const plain: ProgramKey = KEYS[k];
		const textured: boolean = plain.program != Program.Lit;
		for (let face = 0; face < FACES.length; face++) {
			const reflecting: boolean = face == 1;
			const key: ProgramKey = control ? plain : plain.withCubeMap(reflecting);
			const x: float32 = COLUMNS[2 * k + face];
			facing(vec3(x, ROW, 0.0), BASE, textured, added(key, white, cube, sampler));
			facing(vec3(x, -ROW, 0.0), textured ? BASE : times(FACES[face]), textured,
				added(plain, colored[face], cube, sampler));
		}
	}
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
	setCameraPosition(forward.core, EYE);
	setCameraPosition(preset.core, EYE);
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

function same(a: int64, b: int64, by: int64): boolean {
	return apart((a >> 16) & 0xFF, (b >> 16) & 0xFF) <= by &&
		apart((a >> 8) & 0xFF, (b >> 8) & 0xFF) <= by && apart(a & 0xFF, b & 0xFF) <= by;
}

function check(view: CameraView, index: int32): void {
	const name: string = KEYS[index].describe();
	const along: float32 = COLUMNS[2 * index];
	const reflecting: float32 = COLUMNS[2 * index + 1];
	const normal: int64 = rgbAt(view, vec3(along, ROW, 0.0));
	const reflected: int64 = rgbAt(view, vec3(reflecting, ROW, 0.0));
	const normalReference: int64 = rgbAt(view, vec3(along, -ROW, 0.0));
	const reflectedReference: int64 = rgbAt(view, vec3(reflecting, -ROW, 0.0));
	console.log(`cube reflection: ${name}: frame ${stage} normal ${normal} ` +
		`(reference ${normalReference}), reflected ${reflected} (reference ${reflectedReference})`);
	if (!same(normal, normalReference, TOLERANCE)) {
		fail(`${name}: along the normal it drew ${normal}, not the +X texel times the colour, ` +
			`${normalReference}`);
	}
	if (!same(reflected, reflectedReference, TOLERANCE)) {
		fail(`${name}: along the reflected view it drew ${reflected}, not the -Z texel times the ` +
			`colour, ${reflectedReference}`);
	}
	if (same(normalReference, reflectedReference, DISTINCT)) {
		fail(`${name}: the two references drew one colour: ${normalReference}`);
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (refresh(scene, items) != 12) { fail("the scene does not draw its twelve quads"); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	if (pixelArt) {
		const drawn: Result<int32, PixelArtError> =
			renderPixelArt(preset, items, cameraValues, lights, SCREEN);
		if (!drawn.ok) { fail(`refused: ${drawn.error.toString()}`); }
	} else {
		const drawn: Result<int32, ForwardError> =
			renderForward(forward, items, cameraValues, lights, WIDTH, HEIGHT);
		if (!drawn.ok) { fail(`refused: ${drawn.error.toString()}`); }
	}
	const readable: boolean = voidCaptureBackend() != 0;
	if (readable) {
		if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
		for (let k = 0; k < KEYS.length; k++) { check(view, k as int32); }
	}
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	if (failures > 0) { voidCaptureExit(1); }
	if (!readable) {
		console.log(`cube reflection: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS cube reflection: a material's cube multiplies the surface colour along " +
		"the normal and along the reflected view");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
