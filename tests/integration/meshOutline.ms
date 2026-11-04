// PENDING3D: readback-held-mesh-outline
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { RenderState } from "../../src/gpu/state";
import { Material, Phase, UniformBlock } from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addBox, addQuad } from "../../src/void3d/meshData";
import { MeshOutlineError, outline, outlineBlock } from "../../src/void3d/meshOutline";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH, OUTLINE_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightError,
	addMeshNode, addOutlineNode, setAmbient, refresh, collectLights,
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

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const RED: Rgba = { red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0 };
const MAGENTA: Rgba = { red: 1.0, green: 0.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const HALF: float32 = 0.5;
const SIZE: float32 = 0.25;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_OUTLINE_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH + OUTLINE_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL mesh outline: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function stop(message: string): void {
	console.log(`FAIL mesh outline: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function added(base: Material, values: Vec<float32>): MaterialId {
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const made: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...base, uniforms: reserved.value });
	if (made.ok) { return made.value; }
	stop(`a material was refused: ${made.error.toString()}`);
	unreachable;
}

function cube(): MeshId {
	let mesh: MeshData = MeshData.empty();
	const boxed: Result<int32, MeshError> = addBox(mesh, {
		base: vec3(0.0, -HALF, 0.0), size: vec3(1.0, 1.0, 1.0), yaw: 0.0, tilt: 0.0, color: RED,
	});
	const bottom: Result<int32, MeshError> = addQuad(
		mesh, vec3(-HALF, -HALF, -HALF), vec3(HALF, -HALF, -HALF), vec3(HALF, -HALF, HALF),
		vec3(-HALF, -HALF, HALF), vec3(0.0, -1.0, 0.0), RED,
	);
	if (!boxed.ok || !bottom.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function init(): void {
	gfxSetup();
	const lit: Material =
		Material.keyed(ProgramKey.of(Program.Lit), RenderState.defaults(), Phase.Opaque);
	const solid: MaterialId = added(lit, [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]);
	const placed: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), Transform3D.identity(), cube(), solid);
	if (!placed.ok) { unreachable; }
	if (!control) {
		const block: Result<Vec<float32>, MeshOutlineError> =
			outlineBlock({ size: SIZE, distance: 0.0, color: MAGENTA });
		if (!block.ok) { unreachable; }
		const ring: MaterialId = added(Material.outline(false), block.value);
		const outlined: Result<NodeId3D, SceneError> = addOutlineNode(scene, placed.value, ring);
		if (!outlined.ok) { stop(`addOutlineNode refused: ${outlined.error.toString()}`); }
	}
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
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

function ringPixel(view: CameraView, edge: Vec3, normal: Vec3): int64 {
	const from: Vec3 = view.project(edge, SCREEN, true);
	const to: Vec3 = view.project(edge + normal.scaled(SIZE), SCREEN, true);
	const x: int32 = ((from.x + to.x) * 0.5) as int32;
	const y: int32 = ((from.y + to.y) * 0.5) as int32;
	return voidCapturePixel(0, x, y) >> 8;
}

function rgbAt(view: CameraView, point: Vec3): int64 {
	const at: Vec3 = view.project(point, SCREEN, true);
	return voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
}

function isMagenta(rgb: int64): boolean {
	return ((rgb >> 16) & 0xFF) > 200 && ((rgb >> 8) & 0xFF) < 60 && (rgb & 0xFF) > 200;
}

function isRed(rgb: int64): boolean {
	return ((rgb >> 16) & 0xFF) > 200 && ((rgb >> 8) & 0xFF) < 60 && (rgb & 0xFF) < 60;
}

function isBackground(rgb: int64): boolean {
	const red: int64 = (rgb >> 16) & 0xFF;
	const blue: int64 = rgb & 0xFF;
	return red >= 49 && red <= 53 && blue >= 49 && blue <= 53;
}

function check(view: CameraView): void {
	const above: int64 = ringPixel(view, vec3(0.0, HALF, -HALF), vec3(0.0, 0.0, -1.0));
	const below: int64 = ringPixel(view, vec3(0.0, -HALF, HALF), vec3(0.0, -1.0, 0.0));
	const front: int64 = rgbAt(view, vec3(0.0, 0.0, HALF));
	const top: int64 = rgbAt(view, vec3(0.0, HALF, 0.0));
	const clear: int64 = ringPixel(view, vec3(0.0, HALF, -HALF), vec3(0.0, 0.0, -4.0));
	console.log(`mesh outline: frame ${stage} ring above ${above}, below ${below}, ` +
		`front ${front}, top ${top}, past the ring ${clear}`);
	if (!isMagenta(above)) { fail(`no outline ring above the cube: ${above}`); }
	if (!isMagenta(below)) { fail(`no outline ring below the cube: ${below}`); }
	if (!isRed(front) || !isRed(top)) {
		fail(`the outline drew over the cube: front ${front}, top ${top}`);
	}
	if (!isBackground(clear)) { fail(`the ring reached past its size: ${clear}`); }
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	const expected: int32 = control ? 1 : 2;
	if (refresh(scene, items) != expected) { fail(`the scene does not draw ${expected} items`); }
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
		console.log(`mesh outline: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS mesh outline: the ring shows beyond the cube's silhouette, not over it");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
