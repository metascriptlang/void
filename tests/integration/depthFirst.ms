// The opaque list's depth ahead of the scene changes no pixel: tilted boxes through one another, two
// squares of two materials in one plane, whose later one loses, a wireframe with a box behind it and a
// half clear square, drawn without it, with it, and with both the depths reversed.
import { gfxSetup } from "../../src/host/gpu";
import { Vec4, quatBetween, vec3 } from "../../src/math/math3d";
import { MeshData, Rgba } from "../../src/void3d/meshData";
import { LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_LENGTH, Program, VERTEX_UNIFORM_LENGTH } from "../../src/void3d/gpu3d";
import { Blend, BlendMode, Compare, RenderState } from "../../src/gpu/state";
import { Material, Phase } from "../../src/void3d/material";
import { DrawContext, DrawItem, MaterialId, addMaterial } from "../../src/void3d/draw";
import { Scene3D, Transform3D, collectLights, refresh, setAmbient } from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import {
	ForwardRenderer, FORWARD_UNIFORM_LENGTH, renderFrame, setDepthFirst, setReverseDepth,
} from "../../src/void3d/forwardRenderer";
import { DepthFirst } from "../../src/void3d/depthFirst";
import {
	voidCaptureBackend, voidCaptureExit, voidCaptureGrab, voidCapturePixel, voidCaptureSlotsDiffer,
} from "../capture/capture.h";
import { rgbOf } from "../capture/pixels";
import { accepted } from "../harness/accepted";
import { cubeMesh } from "../harness/cubes";
import { litMaterial } from "../harness/materials";
import { materialBlock } from "../harness/materialBlock";
import { placedMesh } from "../harness/placedMesh";
import { addFacingSquare } from "../harness/squares";
import { addSunToward } from "../harness/sun";
import { voidRunConfigured } from "../harness/window";

const WIDTH: int32 = 480;
const HEIGHT: int32 = 360;
const BOXES: int32 = 60;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

const context: DrawContext =
	DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH + 8 * MATERIAL_UNIFORM_LENGTH);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = accepted(ForwardRenderer.create(context, BLACK), "the renderer");
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL depth first: ${message}`);
	voidCaptureExit(1);
}

function lit(pass: RenderState, phase: Phase, alpha: float32): MaterialId {
	return accepted(addMaterial(context, {
		...Material.plain(Program.Lit, pass, phase),
		uniforms: materialBlock(context, [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, alpha]),
	}), "a material");
}

function square(half: float32, red: float32, green: float32, blue: float32): MeshData {
	let data: MeshData = MeshData.empty();
	addFacingSquare(data, half, { red: red, green: green, blue: blue, alpha: 1.0 });
	return data;
}

function sine(turn: float32): float32 { return Math.sin(turn) as float32; }

function at(x: float32, y: float32, z: float32): Transform3D {
	return { ...Transform3D.identity(), position: vec3(x, y, z) };
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	setAmbient(scene, vec3(0.3, 0.3, 0.3));
	const _sun = addSunToward(scene, vec3(-0.4, -0.8, -0.5), 1.0);
	const plain: MaterialId = litMaterial(context);
	for (let i: int32 = 0; i < BOXES; i++) {
		const t: float32 = i as float32;
		const ink: Rgba = {
			red: 0.2 + 0.8 * ((i % 3) as float32) / 2.0, green: 0.2 + 0.8 * ((i % 5) as float32) / 4.0,
			blue: 0.2 + 0.8 * ((i % 7) as float32) / 6.0, alpha: 1.0,
		};
		const turn = vec3(sine(t * 1.7), 0.6 + sine(t + 1.57), sine(t * 0.9 + 1.0)).normalized();
		const place: Transform3D = {
			position: vec3(sine(t * 2.4) * 3.2, sine(t * 1.9 + 1.57) * 2.2, sine(t * 0.7) * 4.0),
			rotation: quatBetween(vec3(0.0, 1.0, 0.0), turn),
			scale: vec3(1.0, 1.0, 1.0),
		};
		const _box = placedMesh(scene, place, cubeMesh(0.7, ink), plain);
	}
	const other: MaterialId = litMaterial(context);
	const _first = placedMesh(scene, at(-3.0, 2.2, 4.5), square(0.8, 1.0, 0.0, 0.0), plain);
	const _second = placedMesh(scene, at(-2.4, 1.8, 4.5), square(0.8, 0.0, 1.0, 0.0), other);
	const wire: MaterialId =
		lit({ ...RenderState.defaults(), wireframe: true }, Phase.Opaque, 1.0);
	const _wire = placedMesh(
		scene, at(2.6, -1.4, 4.6), cubeMesh(0.9, { red: 1.0, green: 1.0, blue: 0.0, alpha: 1.0 }), wire);
	const masked: MaterialId = lit(
		RenderState.defaults().withBlend(Blend.SourceAlpha, Blend.OneMinusSourceAlpha), Phase.Opaque, 0.4);
	const _masked = placedMesh(scene, at(2.4, 1.6, 5.0), square(1.0, 0.0, 1.0, 1.0), masked);
	const clear: MaterialId = lit(
		RenderState.defaults().withBlendMode(BlendMode.Alpha).withDepth(false, Compare.Less), Phase.Alpha, 0.5);
	const _clear = placedMesh(scene, at(-1.6, -1.6, 4.0), square(1.2, 1.0, 0.0, 1.0), clear);
}

function draw(first: boolean, reversed: boolean, slot: int32): void {
	setDepthFirst(forward, first);
	setReverseDepth(forward, reversed);
	const count: int32 = refresh(scene, items);
	if (count != BOXES + 5) { fail(`the scene draws ${count} items`); }
	if (!collectLights(scene, lights).ok) { unreachable; }
	const camera: Camera3D = {
		position: vec3(1.5, 1.0, 12.0), yaw: 0.12, pitch: -0.08, nearPlane: 0.1, farPlane: 100.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.7 },
	};
	const view: CameraView = accepted(camera.resolve(WIDTH, HEIGHT), "the camera");
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (voidCaptureGrab(slot) == 0) { fail("readback failed"); }
}

function admittedItems(): int32 {
	const pass: DepthFirst | null = forward.depthFirst;
	return pass === null ? 0 : pass.order.length as int32;
}

function same(what: string): void {
	const differ: int32 = voidCaptureSlotsDiffer();
	if (differ != 0) { fail(`${differ} pixels differ ${what}`); }
}

function frame(): void {
	if (stage == 0) {
		draw(false, false, 0);
		let shown: int32 = 0;
		for (let y = 0; y < HEIGHT; y++) {
			for (let x = 0; x < WIDTH; x++) { if (rgbOf(voidCapturePixel(0, x, y)) != 0) { shown++; } }
		}
		if (shown < WIDTH * HEIGHT / 4) { fail(`the scene covers ${shown} pixels`); }
	} else if (stage == 1) {
		draw(true, false, 1);
		if (admittedItems() != BOXES + 2) { fail(`${admittedItems()} items went ahead of the scene`); }
		same("with the depth first");
	} else if (stage == 2) {
		draw(false, true, 0);
	} else {
		draw(true, true, 1);
		same("with the depth first and reversed");
		console.log("PASS depth first: the scene is the same with its depth drawn ahead, either way round");
		voidCaptureExit(0);
	}
	stage++;
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
