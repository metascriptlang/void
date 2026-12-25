// A 2D node over the scene at a follower's depth: a wall nearer than the point covers the half of
// the label it stands before, and none of it once the point is nearer than the wall; at the screen's size
// and with the frame prepared at half of it. VOID_SCREEN_DEPTH_OFF=1 keeps the scene's depth out of the pass.
import { gfxSetup, setScreenDepth } from "../../src/host/gpu";
import { Vec4, vec3 } from "../../src/math/math3d";
import { commit, endPass } from "../../src/gpu/door";
import { FilterMode } from "../../src/gpu/state";
import { beginScreenPass } from "../../src/gpu/target";
import { NodeRef, Scene2D, setDepth } from "../../src/void2d/node";
import { add, create, drawScreen, prepare } from "../../src/void2d/scene";
import { setup2d } from "../../src/void2d/draw";
import { rgba } from "../../src/void2d/types";
import { Material, MaterialKind } from "../../src/void3d/material";
import { MATERIAL_SOLID } from "../../src/void3d/materialBlock";
import { MeshData, Rgba, addQuad } from "../../src/void3d/meshData";
import {
	Program, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import { DrawContext, DrawItem, addMeshData, addMaterial } from "../../src/void3d/draw";
import {
	NodeId3D, Scene3D, Transform3D, addGroup, addMeshNode, collectLights, refresh, setAmbient, setLocal,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { Follow, followedPlace } from "../../src/void3d/follower";
import { LowResView } from "../../src/void3d/blit";
import {
	ForwardRenderer, FORWARD_UNIFORM_LENGTH, drawDepthToScreen, drawToScreenScaled, prepareFrame,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";
import { accepted } from "../harness/accepted";
import { capturedAt } from "../capture3d/viewPixels";
import { materialBlock } from "../harness/materialBlock";
import { depthAsAsked } from "../harness/reverseDepth";
import { voidRunConfigured } from "../harness/window";

struct Stage {
	name: string;
	divisor: int32;
	headZ: float32;
	cut: boolean;
}

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const LABEL_HEIGHT: float32 = 20.0;
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const STAGES: Vec<Stage> = [
	{ name: "behind", divisor: 1, headZ: -2.0, cut: true },
	{ name: "before", divisor: 1, headZ: 2.0, cut: false },
	{ name: "behind at half size", divisor: 2, headZ: -2.0, cut: true },
	{ name: "before at half size", divisor: 2, headZ: 2.0, cut: false },
];
const FRAMES: int32 = 3;
const off: boolean = voidCaptureEnvInt("VOID_SCREEN_DEPTH_OFF", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
const scene: Scene3D = Scene3D.create(context);
const forward = depthAsAsked(accepted(ForwardRenderer.create(context, GREY), "the forward preset"));
const head: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
const hud: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 0.0));
const label: NodeRef = hud.rect(WIDTH as float32, LABEL_HEIGHT, rgba(1.0, 0.0, 1.0, 1.0));
let stage: int32 = 0;
let frames: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL screen depth: ${STAGES[stage].name}: ${message}`);
	voidCaptureExit(1);
}

function wall(): void {
	let data: MeshData = MeshData.empty();
	if (!addQuad(data, vec3(-3.0, -2.0, 0.0), vec3(0.0, -2.0, 0.0), vec3(0.0, 2.0, 0.0), vec3(-3.0, 2.0, 0.0),
		vec3(0.0, 0.0, 1.0), WHITE).ok) { unreachable; }
	const mesh = addMeshData(context, data);
	if (!mesh.ok) { unreachable; }
	const block = materialBlock(context, [0.0, 0.0, MATERIAL_SOLID, 0.0, 1.0, 1.0, 1.0, 1.0]);
	const material = addMaterial(context,
		{ ...Material.ofKind(Program.Lit, MaterialKind.Opaque), uniforms: block });
	if (!material.ok) { unreachable; }
	if (!addMeshNode(scene, scene.rootId(), Transform3D.identity(), mesh.value, material.value).ok) { unreachable; }
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	if (voidCaptureEnvInt("VOID_SCREEN_DEPTH_UNASKED", 0) == 0) { setScreenDepth(true); }
	gfxSetup();
	setup2d();
	hud.add(label);
	setAmbient(scene, vec3(0.6, 0.6, 0.6));
	wall();
}

function viewAt(width: int32, height: int32): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 10.0), yaw: 0.0, pitch: 0.0, nearPlane: 1.0, farPlane: 21.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.6 },
	};
	const view = camera.resolve(width, height);
	if (view.ok) { return view.value; }
	unreachable;
}

function isLabel(x: float32): boolean {
	const rgb: int64 = capturedAt(viewAt(WIDTH, HEIGHT), vec3(x, 0.0, 0.0), SCREEN) >> 8;
	return ((rgb >> 16) & 0xFF) > 200 && ((rgb >> 8) & 0xFF) < 60 && (rgb & 0xFF) > 200;
}

function frame(): void {
	const now: Stage = STAGES[stage];
	setLocal(scene, head, Transform3D.fromTranslation(vec3(0.0, 0.0, now.headZ)));
	const _drawn: int32 = refresh(scene, items);
	if (!collectLights(scene, lights).ok) { unreachable; }
	const width: int32 = WIDTH / now.divisor;
	const height: int32 = HEIGHT / now.divisor;
	viewAt(width, height).writeCameraBlock(cameraValues);
	const prepared = prepareFrame(forward, items, cameraValues, lights, width, height);
	if (!prepared.ok) { fail(`the frame was refused: ${prepared.error.toString()}`); }
	const place = scene.followedPlace(
		head, viewAt(WIDTH, HEIGHT), SCREEN, 1.0, WIDTH as float32, LABEL_HEIGHT,
		{ ...Follow.defaults(), alignX: 0.5, alignY: 0.5 });
	label.setPosition(place.x, place.y).setDepth(place.depth);
	hud.prepare(WIDTH as float32, HEIGHT as float32, 1.0);
	beginScreenPass(GREY);
	drawToScreenScaled(forward, WIDTH, HEIGHT, FilterMode.Nearest);
	const held: boolean = !off && drawDepthToScreen(forward, WIDTH, HEIGHT);
	hud.drawScreen();
	endPass();
	commit();
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	frames = frames + 1;
	if (frames < FRAMES) { return; }
	if (!off && !held) { fail("the screen pass took no depth"); }
	if (!isLabel(1.0)) { fail("the label is missing where nothing stands before it"); }
	if (now.cut && isLabel(-1.0)) { fail("the wall did not cut the label behind it"); }
	if (!now.cut && !isLabel(-1.0)) { fail("the wall cut a label nearer than it"); }
	frames = 0;
	stage = stage + 1;
	if (stage < STAGES.length) { return; }
	console.log("PASS screen depth: a label is cut by what stands before it");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
