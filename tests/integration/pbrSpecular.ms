// PENDING3D: readback-held-pbr-specular
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import {
	Mat4, Vec3, Vec4, vec3, vec4, quatBetween, identity, linearToSrgb,
} from "../../src/math/math3d";
import { RenderState } from "../../src/gpu/state";
import {
	Material, Phase, UniformBlock, pbrBlock, appendColorTransform,
} from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";
import {
	PbrResponseError, PbrSurface, pbrDielectricF0, pbrDefaultDielectricF0,
} from "../../src/void3d/pbrResponse";
import { materialColorMatrixRaw, ColorMatrixError } from "../../src/void3d/colorMatrixPass";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH, PBR_MATERIAL_UNIFORM_LENGTH, PBR_SPECULAR, PBR_REFLECTANCE,
	COLOR_TRANSFORM_LENGTH,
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
const HALF: float32 = 0.5;
const ROUGHNESS: float32 = 0.5;
const TINT: Vec3 = { x: 1.0, y: 0.25, z: 0.25 };
const REFLECTANCE: float32 = 1.0;
const TINTED_AT: Vec3 = { x: -0.8, y: 0.6, z: 0.0 };
const DEFAULT_AT: Vec3 = { x: 0.8, y: 0.6, z: 0.0 };
const REFERENCE_AT: Vec3 = { x: -1.6, y: -0.6, z: 0.0 };
const TRANSFORMED_AT: Vec3 = { x: 0.0, y: -0.6, z: 0.0 };
const PLAIN_AT: Vec3 = { x: 1.6, y: -0.6, z: 0.0 };
const BASE: Vec4 = { x: 0.8, y: 0.4, z: 0.1, w: 1.0 };
const ADD: Vec3 = { x: 0.1, y: -0.05, z: 0.2 };
const SATURATION: float32 = -0.6;
const PBR_TOLERANCE: int64 = 4;
const TRANSFORM_TOLERANCE: int64 = 3;
const DISTINCT: int64 = 12;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_PBR_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + 2 * PBR_MATERIAL_UNIFORM_LENGTH +
	3 * (MATERIAL_UNIFORM_LENGTH + COLOR_TRANSFORM_LENGTH),
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
const moved: Vec4 = transformedBase();
const tintedBytes: Vec3 = expectedBytes(TINTED_AT, pbrDielectricF0(TINT, REFLECTANCE));
const defaultBytes: Vec3 = expectedBytes(DEFAULT_AT, pbrDefaultDielectricF0());
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL pbr specular: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function stop(message: string): void {
	console.log(`FAIL pbr specular: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function saturation(): Mat4 {
	return identity().colorSaturated(SATURATION);
}

function transformedBase(): Vec4 {
	const raw: Result<Vec4, ColorMatrixError> = materialColorMatrixRaw(BASE, saturation());
	if (!raw.ok) { stop(`materialColorMatrixRaw refused: ${raw.error.toString()}`); }
	if (!raw.ok) { unreachable; }
	const color: Vec4 = vec4(raw.value.x + ADD.x, raw.value.y + ADD.y, raw.value.z + ADD.z,
		raw.value.w);
	const unit = (value: float32): boolean => value >= 0.0 && value <= 1.0;
	if (!unit(color.x) || !unit(color.y) || !unit(color.z)) {
		stop(`the transformed colour ${color.x} ${color.y} ${color.z} leaves 0..1`);
	}
	return color;
}

function toByte(linear: float32): int64 {
	const encoded: float32 = linearToSrgb(Math.min(Math.max(linear, 0.0), 1.0) as float32);
	return Math.round(encoded * 255.0) as int64;
}

function expectedBytes(at: Vec3, f0: Vec3): Vec3 {
	const surface: PbrSurface = {
		linearAlbedo: vec3(0.0, 0.0, 0.0),
		properties: { metalness: 0.0, roughness: ROUGHNESS, occlusion: 1.0 },
		dielectricF0: f0,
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

function added(key: ProgramKey, values: Vec<float32>): MaterialId {
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const made: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque), uniforms: reserved.value,
	});
	if (made.ok) { return made.value; }
	stop(`a material was refused: ${made.error.toString()}`);
	unreachable;
}

function pbrMaterial(tinted: boolean): MaterialId {
	const key: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const block: Result<Vec<float32>, PbrResponseError> =
		pbrBlock(key, { metalness: 0.0, roughness: ROUGHNESS, occlusion: 1.0 });
	if (!block.ok) { unreachable; }
	let values: Vec<float32> = block.value;
	if (tinted && !control) {
		values[PBR_SPECULAR] = TINT.x;
		values[PBR_SPECULAR + 1] = TINT.y;
		values[PBR_SPECULAR + 2] = TINT.z;
		values[PBR_REFLECTANCE] = REFLECTANCE;
	}
	return added(key, values);
}

function litMaterial(transformed: boolean): MaterialId {
	let values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!transformed || control) { return added(ProgramKey.of(Program.Lit), values); }
	const key: ProgramKey = ProgramKey.of(Program.Lit).withColorTransform();
	appendColorTransform(values, key, saturation(), ADD);
	return added(key, values);
}

function facing(at: Vec3, color: Rgba, made: MaterialId): void {
	let mesh: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addQuad(
		mesh, vec3(-HALF, -HALF, 0.0), vec3(HALF, -HALF, 0.0), vec3(HALF, HALF, 0.0),
		vec3(-HALF, HALF, 0.0), vec3(0.0, 0.0, 1.0), color,
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), Transform3D.fromTranslation(at), uploaded.value, made);
	if (!placed.ok) { unreachable; }
}

function rgba(color: Vec4): Rgba {
	return { red: color.x, green: color.y, blue: color.z, alpha: color.w };
}

function init(): void {
	console.log(`pbr specular: expected tinted ${tintedBytes.x} ${tintedBytes.y} ` +
		`${tintedBytes.z}, default ${defaultBytes.x} ${defaultBytes.y} ${defaultBytes.z}; ` +
		`transformed colour ${moved.x} ${moved.y} ${moved.z}`);
	if (apart(tintedBytes.x as int64, defaultBytes.x as int64) < DISTINCT ||
		apart(tintedBytes.y as int64, defaultBytes.y as int64) < DISTINCT) {
		stop("the tinted and default speculars are too close to tell apart");
	}
	gfxSetup();
	facing(TINTED_AT, BLACK, pbrMaterial(true));
	facing(DEFAULT_AT, BLACK, pbrMaterial(false));
	facing(REFERENCE_AT, rgba(moved), litMaterial(false));
	facing(TRANSFORMED_AT, rgba(BASE), litMaterial(true));
	facing(PLAIN_AT, rgba(BASE), litMaterial(false));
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

function nearBytes(rgb: int64, bytes: Vec3): boolean {
	return channelsWithin(rgb, bytes.x as int64, bytes.y as int64, bytes.z as int64,
		PBR_TOLERANCE);
}

function same(a: int64, b: int64, by: int64): boolean {
	return channelsWithin(a, (b >> 16) & 0xFF, (b >> 8) & 0xFF, b & 0xFF, by);
}

function check(view: CameraView): void {
	const tinted: int64 = rgbAt(view, TINTED_AT);
	const plainSpecular: int64 = rgbAt(view, DEFAULT_AT);
	const reference: int64 = rgbAt(view, REFERENCE_AT);
	const transformed: int64 = rgbAt(view, TRANSFORMED_AT);
	const plain: int64 = rgbAt(view, PLAIN_AT);
	console.log(`pbr specular: frame ${stage} tinted ${tinted}, default ${plainSpecular}, ` +
		`transformed ${transformed}, reference ${reference}, untransformed ${plain}`);
	if (!nearBytes(plainSpecular, defaultBytes)) {
		fail(`the default specular drew ${plainSpecular}, not the oracle's F0 0.04 highlight`);
	}
	if (!nearBytes(tinted, tintedBytes)) {
		fail(`the tinted specular drew ${tinted}, not the oracle's tinted highlight`);
	}
	if (!same(transformed, reference, TRANSFORM_TOLERANCE)) {
		fail(`the colour transform drew ${transformed}, not materialColorMatrixRaw plus the ` +
			`add, ${reference}`);
	}
	if (same(transformed, plain, DISTINCT)) {
		fail(`the colour transform drew the untransformed colour: ${transformed} against ${plain}`);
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
		console.log(`pbr specular: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS pbr specular: a tinted reflectance and the default match the pbr oracle, " +
		"and a saturation matrix and add match materialColorMatrixRaw plus the add");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
