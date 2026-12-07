import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, quatBetween } from "../../src/math/math3d";
import { RenderState } from "../../src/gpu/state";
import { Material, Phase, UniformBlock } from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addBox } from "../../src/void3d/meshData";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH, MATERIAL_COLOR, VertexLayout,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError, StreamError,
	addMeshData, addMaterial, addStreamMesh, writeStream, writeStreamRows,
	reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightError, LightInstance, LightKind,
	addMeshNode, addLightNode, setAmbient, setMeshInstances, setPickable, refresh, collectLights,
} from "../../src/void3d/scene";
import { PickError, PickHit, pickNearest, pickedInstance } from "../../src/void3d/pick";
import { Ray } from "../../src/void3d/ray";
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

// One lit box drawn at three rows of a MeshInstances stream in one draw; frame 1 moves row 1 by a
// partial write and reads that it moved while rows 0 and 2 stayed; pick names the row under a ray.
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const EYE: Vec3 = { x: 0.0, y: 0.0, z: 4.0 };
const PLACES: Vec3[] = [{ x: -1.5, y: 0.0, z: 0.0 }, { x: 0.0, y: 0.0, z: 0.0 }, { x: 1.5, y: 0.0, z: 0.0 }];
const MOVED: Vec3 = { x: 0.0, y: 1.6, z: 0.0 };
const SIDE: float32 = 0.6;
const FRAMES: int32 = 2;
const control: boolean = voidCaptureEnvInt("VOID_MESH_INSTANCES_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let stream: MeshId = { store: 0, index: 0, generation: 0 };
let node: NodeId3D = scene.rootId();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL mesh instances: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function rowsAt(places: Readonly<Span<Vec3>>): Vec<float32> {
	let rows: Vec<float32> = [];
	for (const p of places) {
		for (const v of [1.0, 0.0, 0.0, p.x, 0.0, 1.0, 0.0, p.y, 0.0, 0.0, 1.0, p.z,
			1.0, 1.0, 1.0, 1.0]) {
			rows.push(v as float32);
		}
	}
	return rows;
}

function material(): MaterialId {
	const key: ProgramKey = ProgramKey.of(Program.Lit);
	let values: Vec<float32> = new Array(MATERIAL_UNIFORM_LENGTH);
	for (let i = 0; i < 4; i++) { values[MATERIAL_COLOR + i] = 1.0; }
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const made: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque), uniforms: reserved.value,
	});
	if (made.ok) { return made.value; }
	unreachable;
}

function init(): void {
	gfxSetup();
	let mesh: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addBox(mesh, {
		base: vec3(0.0, -SIDE * 0.5, 0.0), size: vec3(SIDE, SIDE, SIDE), yaw: 0.0, tilt: 0.0,
		color: WHITE,
	});
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const made: Result<MeshId, StreamError> = addStreamMesh(context, 4, VertexLayout.MeshInstances);
	if (!made.ok) { unreachable; }
	stream = made.value;
	const placed: Result<NodeId3D, SceneError> = addMeshNode(
		scene, scene.rootId(), Transform3D.identity(), uploaded.value, material(),
	);
	if (!placed.ok) { unreachable; }
	node = placed.value;
	setPickable(scene, node, true);
	if (!setMeshInstances(scene, node, { stream: stream, first: 0, count: 3 }).ok) { unreachable; }
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0), radius: 0.0, power: 1.0, priority: 0,
	};
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(), rotation: quatBetween(vec3(0.0, 0.0, 1.0), vec3(0.0, -0.3, -1.0).normalized()),
	}, sun);
	setAmbient(scene, vec3(0.3, 0.3, 0.3));
	setCameraPosition(forward.core, EYE);
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 10.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false },
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function drawnAt(view: CameraView, point: Vec3, background: int64): boolean {
	const at: Vec3 = view.project(point, SCREEN, true);
	return (voidCapturePixel(0, at.x as int32, at.y as int32) >> 8) != background;
}

function check(view: CameraView): void {
	const corner: Vec3 = view.project(vec3(0.0, -2.0, 0.0), SCREEN, true);
	const background: int64 = voidCapturePixel(0, corner.x as int32, corner.y as int32) >> 8;
	const moved: boolean = stage > 0;
	for (let i = 0; i < 3; i++) {
		const place: Vec3 = i == 1 && moved ? MOVED : PLACES[i];
		if (!drawnAt(view, place, background)) { fail(`row ${i} is not drawn at its place`); }
	}
	if (moved && drawnAt(view, PLACES[1], background)) {
		fail("row 1 is still drawn where it was before its partial write");
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (stage == 0 && !writeStream(context, stream, rowsAt(PLACES), 3).ok) { fail("writeStream refused"); }
	if (stage == 1 && !control) {
		const moved: Vec3[] = [MOVED];
		const one = writeStreamRows(context, stream, 1, rowsAt(moved), 1);
		if (!one.ok) { fail(`writeStreamRows refused: ${one.error.toString()}`); }
	}
	if (refresh(scene, items) != 1) { fail("the scene does not hold one item"); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	const drawn: Result<int32, ForwardError> =
		renderForward(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (drawn.ok && drawn.value != 1) { fail(`three instances took ${drawn.value} draws, not one`); }
	const ray: Ray = { origin: vec3(PLACES[2].x, 0.0, 4.0), direction: vec3(0.0, 0.0, -1.0) };
	const hit: Result<PickHit, PickError> = pickNearest(scene, ray);
	if (!hit.ok || pickedInstance(scene, ray, hit.value) != 2) { fail("pick did not name row 2"); }
	const readable: boolean = voidCaptureBackend() != 0;
	if (readable) {
		if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
		check(view);
	}
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	if (failures > 0) { voidCaptureExit(1); }
	if (!readable) {
		console.log(`mesh instances: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS mesh instances: three rows in one draw, a partial write moves one row and " +
		"leaves the others, pick names the row under the ray");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
