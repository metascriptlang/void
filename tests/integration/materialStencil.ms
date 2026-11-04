// PENDING3D: readback-held-material-stencil
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { RenderState, Stencil, StencilOp, Compare } from "../../src/gpu/state";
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

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const RED: Rgba = { red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0 };
const GREEN: Rgba = { red: 0.0, green: 1.0, blue: 0.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const WRITER_HALF: float32 = 0.5;
const TESTER_HALF: float32 = 1.5;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_STENCIL_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + 2 * MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL material stencil: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(context, GREY, true);
	if (made.ok) { return made.value; }
	unreachable;
}

function writing(): Stencil {
	return Stencil.defaults()
		.withOps(StencilOp.Keep, StencilOp.Keep, StencilOp.Replace)
		.withReference(1);
}

function testing(): Stencil {
	return Stencil.defaults().withFunc(Compare.Equal, 0xff, 0x00).withReference(1);
}

function material(stencil: Stencil | null, layer: int32): MaterialId {
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { unreachable; }
	const values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const pass: RenderState = RenderState.defaults().withStencil(control ? null : stencil);
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(ProgramKey.of(Program.Lit), pass, Phase.Opaque),
		uniforms: reserved.value, layer: layer,
	});
	if (added.ok) { return added.value; }
	console.log(`FAIL material stencil: a material was refused: ${added.error.toString()}`);
	voidCaptureExit(1);
	unreachable;
}

function facing(z: float32, half: float32, color: Rgba, made: MaterialId): void {
	let mesh: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addQuad(
		mesh, vec3(-half, -half, z), vec3(half, -half, z), vec3(half, half, z),
		vec3(-half, half, z), vec3(0.0, 0.0, 1.0), color,
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), Transform3D.identity(), uploaded.value, made);
	if (!placed.ok) { unreachable; }
}

function init(): void {
	gfxSetup();
	facing(-0.5, WRITER_HALF, RED, material(writing(), 0));
	facing(0.0, TESTER_HALF, GREEN, material(testing(), 1));
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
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

function rgbAt(view: CameraView, point: Vec3): int64 {
	const at: Vec3 = view.project(point, SCREEN, true);
	return voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
}

function isGreen(rgb: int64): boolean {
	return ((rgb >> 8) & 0xFF) > 200 && ((rgb >> 16) & 0xFF) < 60;
}

function isBackground(rgb: int64): boolean {
	const red: int64 = (rgb >> 16) & 0xFF;
	const green: int64 = (rgb >> 8) & 0xFF;
	return red >= 49 && red <= 53 && green >= 49 && green <= 53;
}

function check(view: CameraView): void {
	const inside: int64 = rgbAt(view, vec3(0.0, 0.0, 0.0));
	const corner: int64 = rgbAt(view, vec3(0.4, 0.4, 0.0));
	const outside: int64 = rgbAt(view, vec3(1.0, 0.0, 0.0));
	const above: int64 = rgbAt(view, vec3(0.0, 1.0, 0.0));
	const beyond: int64 = rgbAt(view, vec3(2.0, 0.0, 0.0));
	console.log(`material stencil: frame ${stage} footprint ${inside} ${corner}, ` +
		`tester outside it ${outside} ${above}, beyond the tester ${beyond}`);
	if (!isGreen(inside) || !isGreen(corner)) {
		fail(`the Equal tester did not draw over the writer's footprint: ${inside} ${corner}`);
	}
	if (!isBackground(outside) || !isBackground(above)) {
		fail(`the Equal tester drew outside the writer's footprint: ${outside} ${above}`);
	}
	if (!isBackground(beyond)) { fail(`the background drew ${beyond}`); }
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (refresh(scene, items) != 2) { fail("the scene does not draw its two quads"); }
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
		console.log(`material stencil: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS material stencil: a writer's stencil masks a later Equal tester to its " +
		"footprint, frame after frame");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
