// Occlusion culling changes no pixel, and the GPU does leave boxes out: tilted boxes through one another,
// small ones wholly behind a wall that the camera then sees from the other side, two squares of two materials in
// one plane, whose later one loses, a wireframe (none in a browser) with a box behind it and a half clear square, drawn
// without it, in a frame given no culls, which draws as without it, in one with no depth before it, in
// the next, and in one whose camera jumped to the other side; then all of it reversed.
import "../../src/test/everyRow";
import { gfxSetup } from "../../src/host/gpu";
import { Vec4, quatBetween, vec3 } from "../../src/math/math3d";
import { MeshData, Rgba } from "../../src/void3d/meshData";
import { LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_LENGTH, Program, VERTEX_UNIFORM_LENGTH } from "../../src/void3d/gpu3d";
import { Feature, hasFeature } from "../../src/gpu/feature";
import { Blend, BlendMode, Compare, RenderState } from "../../src/gpu/state";
import { Material, Phase } from "../../src/void3d/material";
import { DrawContext, DrawItem, MaterialId, MeshId, addMaterial, addMeshData } from "../../src/void3d/draw";
import {
	Scene3D, Transform3D, addMeshNode, collectLights, refresh, setAmbient,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import {
	ForwardRenderer, FORWARD_UNIFORM_LENGTH, renderFrame, setOcclusionCulling, setReverseDepth,
} from "../../src/void3d/forwardRenderer";
import { OcclusionRuns, drawsRuns } from "../../src/void3d/occlusion";
import { PHASES, RECORD_BYTES } from "../../src/void3d/occlusion/runs";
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

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const BOXES: int32 = 60;
const BOX_MESHES: int32 = 4;
const HIDDEN: int32 = 12;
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
	console.log(`FAIL occlusion: ${message}`);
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
	const inks: Rgba[] = [
		{ red: 1.0, green: 0.3, blue: 0.2, alpha: 1.0 }, { red: 0.2, green: 0.9, blue: 0.4, alpha: 1.0 },
		{ red: 0.3, green: 0.4, blue: 1.0, alpha: 1.0 }, { red: 1.0, green: 0.9, blue: 0.5, alpha: 1.0 },
	];
	const boxes: MeshId[] = [];
	for (const ink of inks) {
		boxes.push(accepted(addMeshData(context, cubeMesh(0.7, ink)), "a box"));
	}
	for (let i: int32 = 0; i < BOXES; i++) {
		const t: float32 = i as float32;
		const turn = vec3(sine(t * 1.7), 0.6 + sine(t + 1.57), sine(t * 0.9 + 1.0)).normalized();
		const place: Transform3D = {
			position: vec3(sine(t * 2.4) * 3.2, sine(t * 1.9 + 1.57) * 2.2, sine(t * 0.7) * 4.0),
			rotation: quatBetween(vec3(0.0, 1.0, 0.0), turn),
			scale: vec3(1.0, 1.0, 1.0),
		};
		const _box = accepted(
			addMeshNode(scene, scene.rootId(), place, boxes[i % BOX_MESHES], plain), "a box's node");
	}
	const _wall = accepted(addMeshNode(scene, scene.rootId(), {
		...at(-1.8, -0.4, 4.0), scale: vec3(3.0, 2.4, 0.1),
	}, boxes[0], plain), "the wall");
	for (let i: int32 = 0; i < HIDDEN; i++) {
		const across: float32 = (i % 4) as float32;
		const up: float32 = (i / 4) as float32;
		const _small = accepted(addMeshNode(scene, scene.rootId(), {
			...at(-2.9 + across * 0.7, -1.2 + up * 0.7, 3.6), scale: vec3(0.12, 0.12, 0.12),
		}, boxes[i % BOX_MESHES], plain), "a box behind the wall");
	}
	const other: MaterialId = litMaterial(context);
	const _first = placedMesh(scene, at(-3.0, 2.8, 4.5), square(0.8, 1.0, 0.0, 0.0), plain);
	const _second = placedMesh(scene, at(-2.4, 2.4, 4.5), square(0.8, 0.0, 1.0, 0.0), other);
	if (hasFeature(Feature.PolygonModeLine)) {
		const wire: MaterialId =
			lit({ ...RenderState.defaults(), wireframe: true }, Phase.Opaque, 1.0);
		const _wire = placedMesh(scene, at(2.6, -1.4, 4.6),
			cubeMesh(0.9, { red: 1.0, green: 1.0, blue: 0.0, alpha: 1.0 }), wire);
	}
	const masked: MaterialId = lit(
		RenderState.defaults().withBlend(Blend.SourceAlpha, Blend.OneMinusSourceAlpha), Phase.Opaque, 0.4);
	const _masked = placedMesh(scene, at(2.4, 1.6, 5.0), square(1.0, 0.0, 1.0, 1.0), masked);
	const clear: MaterialId = lit(
		RenderState.defaults().withBlendMode(BlendMode.Alpha).withDepth(false, Compare.Less), Phase.Alpha, 0.5);
	const _clear = placedMesh(scene, at(-1.6, -1.6, 4.0), square(1.2, 1.0, 0.0, 1.0), clear);
}

function draw(culled: boolean, byGpu: boolean, reversed: boolean, behind: boolean, slot: int32): void {
	setOcclusionCulling(forward, culled);
	setReverseDepth(forward, reversed);
	const count: int32 = refresh(scene, items);
	if (count != BOXES + HIDDEN + (hasFeature(Feature.PolygonModeLine) ? 6 : 5)) { fail(`the scene draws ${count} items`); }
	if (!collectLights(scene, lights).ok) { unreachable; }
	const camera: Camera3D = {
		position: behind ? vec3(-2.0, 1.5, -11.0) : vec3(1.5, 1.0, 12.0),
		yaw: behind ? 3.0 : 0.12, pitch: -0.08, nearPlane: 0.1, farPlane: 100.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.7 },
	};
	const view: CameraView = accepted(camera.resolve(WIDTH, HEIGHT), "the camera");
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(
		forward, items, cameraValues, lights, WIDTH, HEIGHT, byGpu ? scene.itemCulls : null);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (voidCaptureGrab(slot) == 0) { fail("readback failed"); }
}

function same(what: string): void {
	const differ: int32 = voidCaptureSlotsDiffer();
	if (differ != 0) { fail(`${differ} pixels differ ${what}`); }
}

function requireAhead(chosen: int32, batches: int32): void {
	const runs: OcclusionRuns | null = forward.core.opaqueRuns;
	const items: int32 = runs === null ? 0 : runs.items.length as int32;
	const cut: int32 = runs === null ? 0 : runs.runs.length as int32;
	if (items != chosen || cut != batches) {
		fail(`the GPU chose from ${items} items in ${cut} batches`);
	}
}

when (webgl2 || webgpu) {
	function requireChoice(frame: string, hides: boolean, shows: boolean): void {}
} else {
	import { doorReadBuffer } from "../../src/gpu/doorGpu";

	function chosen(runs: OcclusionRuns, records: Readonly<Vec<uint8>>, pass: int32): int32 {
		let sum: int32 = 0;
		for (let r: int32 = 0; r < (runs.runs.length as int32); r++) {
			const instances: int32 = (r * PHASES + pass) * (RECORD_BYTES as int32) + 4;
			sum += (records[instances] as int32) | ((records[instances + 1] as int32) << 8);
		}
		return sum;
	}

	// Whether the last frame left items out, and whether its late pass brought any back.
	function requireChoice(frame: string, hides: boolean, shows: boolean): void {
		const runs: OcclusionRuns | null = forward.core.opaqueRuns;
		if (runs === null) { return; }
		let records: Vec<uint8> =
			new Array(runs.runCapacity * PHASES * (RECORD_BYTES as int32));
		if (doorReadBuffer(runs.recordBuffer, records) != 1) { fail("the records' readback failed"); }
		const early: int32 = chosen(runs, records, 0);
		const late: int32 = chosen(runs, records, 1);
		const all: int32 = runs.items.length as int32;
		console.log(`occlusion: ${frame}, ${early} early and ${late} late of ${all}`);
		if ((early + late < all) != hides || (late > 0) != shows) {
			fail(`${early} early and ${late} late of ${all} ${frame}`);
		}
	}
}

function requireScene(slot: int32): void {
	let shown: int32 = 0;
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) { if (rgbOf(voidCapturePixel(slot, x, y)) != 0) { shown++; } }
	}
	if (shown < WIDTH * HEIGHT / 4) { fail(`the scene covers ${shown} pixels`); }
}

// Six frames as made, then the same with the depth reversed.
const FRAMES: int32 = 6;

function frame(): void {
	const reversed: boolean = stage >= FRAMES;
	const way: string = reversed ? "reversed, " : "";
	const at: int32 = stage % FRAMES;
	if (at == 0) {
		draw(false, true, reversed, false, 0);
		requireScene(0);
	} else if (at == 1) {
		draw(true, false, reversed, false, 1);
		requireAhead(0, 0);
		same(`${way}given no culls`);
	} else if (at == 2) {
		draw(true, true, reversed, false, 1);
		if (drawsRuns()) { requireAhead(BOXES + HIDDEN + 3, BOX_MESHES + 2); }
		requireChoice(`${way}with no depth before it`, false, false);
		same(`${way}with no depth before it`);
	} else if (at == 3) {
		draw(true, true, reversed, false, 1);
		requireChoice(`${way}after a frame of the same view`, true, false);
		same(`${way}after a frame of the same view`);
	} else if (at == 4) {
		draw(true, true, reversed, true, 1);
		requireChoice(`${way}after the camera jumped to the other side`, true, true);
	} else {
		draw(false, true, reversed, true, 0);
		requireScene(0);
		same(`${way}after the camera jumped to the other side`);
	}
	stage++;
	if (stage == FRAMES * 2) {
		console.log(`PASS occlusion: every frame is the one without it, ${drawsRuns() ? "" : "not "}by the GPU's choice`);
		voidCaptureExit(0);
	}
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
