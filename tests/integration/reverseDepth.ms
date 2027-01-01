// Two walls a centimetre apart, 100 units from a camera with planes at 0.05 and 4000: the green one is
// nearer. The depth as made ties them, so red shows through; setReverseDepth keeps them apart.
import "../../src/test/everyRow";
import { gfxSetup } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { MeshData, Rgba } from "../../src/void3d/meshData";
import { MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH } from "../../src/void3d/gpu3d";
import { DrawContext, DrawItem, MaterialId } from "../../src/void3d/draw";
import {
	Scene3D, Transform3D, collectLights, refresh, setAmbient,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import {
	ForwardRenderer, FORWARD_UNIFORM_LENGTH, renderFrame, setReverseDepth,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureExit, voidCaptureGrab, voidCapturePixel, voidCaptureSlotsDiffer,
} from "../capture/capture.h";
import { channelOf, rgbOf } from "../capture/pixels";
import { accepted } from "../harness/accepted";
import { litMaterial } from "../harness/materials";
import { placedMesh } from "../harness/placedMesh";
import { addFacingSquare } from "../harness/squares";
import { voidRunConfigured } from "../harness/window";

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const RED: Rgba = { red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0 };
const GREEN: Rgba = { red: 0.0, green: 1.0, blue: 0.0, alpha: 1.0 };
const EYE: Vec3 = { x: 40.0, y: 12.0, z: 100.0 };
const APART: float32 = 0.01;
// GLES3, WebGL2 and GL: a clip space that starts at -1 drops most of the bits a small depth keeps.
const FROM_MINUS_ONE: Vec<int32> = [2, 3, 4];

const context: DrawContext =
	DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = accepted(ForwardRenderer.create(context, BLACK), "the renderer");
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let made: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL reverse depth: ${message}`);
	voidCaptureExit(1);
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
	const look: MaterialId = litMaterial(context);
	let front: MeshData = MeshData.empty();
	addFacingSquare(front, 30.0, GREEN);
	let back: MeshData = MeshData.empty();
	addFacingSquare(back, 30.0, RED);
	const behind: Transform3D = { ...Transform3D.identity(), position: vec3(0.0, 0.0, -APART) };
	const _back = placedMesh(scene, behind, back, look);
	const _front = placedMesh(scene, Transform3D.identity(), front, look);
}

// How many pixels of the grab in `slot` show the wall behind; the frame holds the one in front.
function shownThrough(slot: int32): int32 {
	let red: int32 = 0;
	let green: int32 = 0;
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) {
			const seen: uint32 = rgbOf(voidCapturePixel(slot, x, y));
			if (channelOf(seen, 16) > 128) { red++; }
			if (channelOf(seen, 8) > 128) { green++; }
		}
	}
	if (red + green < WIDTH * HEIGHT / 4) { fail(`the walls cover ${red + green} pixels`); }
	return red;
}

function draw(reversed: boolean, slot: int32): int32 {
	setReverseDepth(forward, reversed);
	if (refresh(scene, items) != 2) { fail("the scene does not draw its two walls"); }
	if (!collectLights(scene, lights).ok) { unreachable; }
	const camera: Camera3D = {
		position: EYE, yaw: 0.38, pitch: -0.11, nearPlane: 0.05, farPlane: 4000.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.6 },
	};
	const view: CameraView = accepted(camera.resolve(WIDTH, HEIGHT), "the camera");
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (voidCaptureGrab(slot) == 0) { fail("readback failed"); }
	return shownThrough(slot);
}

function frame(): void {
	if (stage == 0) {
		made = draw(false, 0);
		console.log(`reverse depth: ${made} pixels show the wall behind with the depth as made`);
		if (made == 0) { fail("the depth as made keeps the walls apart, so this proves nothing"); }
	} else if (stage == 1) {
		const turned: int32 = draw(true, 1);
		console.log(`reverse depth: ${turned} with it reversed`);
		const allowed: int32 = FROM_MINUS_ONE.includes(voidCaptureBackend()) ? made / 1000 : 0;
		if (turned > allowed) { fail(`${turned} pixels show the wall behind, over ${allowed}`); }
	} else {
		const _back: int32 = draw(false, 1);
		const differ: int32 = voidCaptureSlotsDiffer();
		if (differ != 0) { fail(`${differ} pixels differ once it is off again`); }
		console.log("PASS reverse depth: a wall a centimetre behind another stays behind it at 100 units");
		voidCaptureExit(0);
	}
	stage++;
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
