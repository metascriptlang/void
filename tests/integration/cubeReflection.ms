import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, quatBetween } from "../../src/math/math3d";
import { RenderState, FilterMode, Wrap } from "../../src/gpu/state";
import { makeCubeImage, makeSampler, makeTextureView } from "../../src/gpu/door";
import { Material, Phase, UniformBlock } from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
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
const HALF: float32 = 0.5;
const NORMAL_AT: Vec3 = { x: -1.2, y: 0.6, z: 0.0 };
const REFLECT_AT: Vec3 = { x: 1.2, y: 0.6, z: 0.0 };
const NORMAL_REFERENCE_AT: Vec3 = { x: -1.2, y: -0.6, z: 0.0 };
const REFLECT_REFERENCE_AT: Vec3 = { x: 1.2, y: -0.6, z: 0.0 };
const BASE: Vec3 = { x: 0.8, y: 0.6, z: 0.9 };
const FACE_PLUS_X: Vec3 = { x: 128.0 / 255.0, y: 64.0 / 255.0, z: 32.0 / 255.0 };
const FACE_MINUS_Z: Vec3 = { x: 32.0 / 255.0, y: 128.0 / 255.0, z: 1.0 };
const TOLERANCE: int64 = 3;
const DISTINCT: int64 = 12;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_CUBE_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + 4 * MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL cube reflection: frame ${stage}: ${message}`);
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

function added(material: Material): MaterialId {
	let values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const made: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...material, uniforms: reserved.value });
	if (made.ok) { return made.value; }
	stop(`a material was refused: ${made.error.toString()}`);
	unreachable;
}

function cubeMaterial(reflection: boolean): MaterialId {
	const key: ProgramKey = control ? ProgramKey.of(Program.Lit) :
		ProgramKey.of(Program.Lit).withCubeMap(reflection);
	const plain: Material = Material.keyed(key, RenderState.defaults(), Phase.Opaque);
	if (control) { return added(plain); }
	const other: uint32 = 0xFF404040;
	const faces: uint32[] = [0xFF204080, other, other, other, other, 0xFFFF8020];
	return added({
		...plain,
		texture15: makeTextureView(makeCubeImage(faces, 1)),
		sampler8: makeSampler(FilterMode.Nearest, Wrap.Clamp),
	});
}

function referenceMaterial(): MaterialId {
	return added(Material.keyed(ProgramKey.of(Program.Lit), RenderState.defaults(), Phase.Opaque));
}

function rgba(color: Vec3): Rgba {
	return { red: color.x, green: color.y, blue: color.z, alpha: 1.0 };
}

function times(face: Vec3): Vec3 {
	return vec3(BASE.x * face.x, BASE.y * face.y, BASE.z * face.z);
}

function facing(at: Vec3, color: Vec3, made: MaterialId): void {
	let mesh: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addQuad(
		mesh, vec3(-HALF, -HALF, 0.0), vec3(HALF, -HALF, 0.0), vec3(HALF, HALF, 0.0),
		vec3(-HALF, HALF, 0.0), vec3(1.0, 0.0, 0.0), rgba(color),
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), Transform3D.fromTranslation(at), uploaded.value, made);
	if (!placed.ok) { unreachable; }
}

function init(): void {
	gfxSetup();
	facing(NORMAL_AT, BASE, cubeMaterial(false));
	facing(REFLECT_AT, BASE, cubeMaterial(true));
	facing(NORMAL_REFERENCE_AT, times(FACE_PLUS_X), referenceMaterial());
	facing(REFLECT_REFERENCE_AT, times(FACE_MINUS_Z), referenceMaterial());
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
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

function same(a: int64, b: int64, by: int64): boolean {
	return apart((a >> 16) & 0xFF, (b >> 16) & 0xFF) <= by &&
		apart((a >> 8) & 0xFF, (b >> 8) & 0xFF) <= by && apart(a & 0xFF, b & 0xFF) <= by;
}

function check(view: CameraView): void {
	const normal: int64 = rgbAt(view, NORMAL_AT);
	const reflected: int64 = rgbAt(view, REFLECT_AT);
	const normalReference: int64 = rgbAt(view, NORMAL_REFERENCE_AT);
	const reflectedReference: int64 = rgbAt(view, REFLECT_REFERENCE_AT);
	console.log(`cube reflection: frame ${stage} normal ${normal} (reference ${normalReference}), ` +
		`reflected ${reflected} (reference ${reflectedReference})`);
	if (!same(normal, normalReference, TOLERANCE)) {
		fail(`the cube map along the normal drew ${normal}, not the +X texel times the colour, ${normalReference}`);
	}
	if (!same(reflected, reflectedReference, TOLERANCE)) {
		fail(`the reflecting cube map drew ${reflected}, not the -Z texel times the colour, ${reflectedReference}`);
	}
	if (same(normal, reflected, DISTINCT)) {
		fail(`the normal and reflected variants drew one colour: ${normal} and ${reflected}`);
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (refresh(scene, items) != 4) { fail("the scene does not draw its four quads"); }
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
		console.log(`cube reflection: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS cube reflection: a material's cube multiplies the surface colour along " +
		"the normal and along the reflected view");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
