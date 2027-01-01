// Two cards, each with a KTX2 texture whose levels are red, green, then blue, and room on the GPU for one
// texture whole (textureBudget.ms). The one out of sight gives its red level up; back in sight it is
// blue, the levels it kept, until its file is read, then red. VOID_TEXTURE_BUDGET_CONTROL=1 asks for
// room enough for both.
import "../../src/test/everyRow";
import { Buffer } from "std/core/buffer";
import { gfxSetup } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { FilterMode, RenderState, Wrap } from "../../src/gpu/state";
import { ImageEntry, loadImage } from "../../src/assets/imageLoad";
import { keepTexturesWithin } from "../../src/assets/textureBudget";
import { LoadState, settleLoads } from "../../src/loader/load";
import { createObjectURL } from "../../src/loader/file";
import { Phase } from "../../src/void3d/material";
import { MeshData, Rgba } from "../../src/void3d/meshData";
import {
	LIGHT_UNIFORM_LENGTH, UNLIT_MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import { DrawContext, DrawItem, addImageTexture } from "../../src/void3d/draw";
import {
	NodeId3D, Scene3D, Transform3D, collectLights, refresh, setVisible,
} from "../../src/void3d/scene";
import { CameraView } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { ForwardRenderer, FORWARD_UNIFORM_LENGTH, renderFrame } from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureEnvInt, voidCaptureExit, voidCaptureGrab,
} from "../capture/capture.h";
import { channelsWithin, rgbOf } from "../capture/pixels";
import { capturedAt } from "../capture3d/viewPixels";
import { accepted } from "../harness/accepted";
import { levelKtx2 } from "../harness/levelKtx2";
import { unlitMaterial } from "../harness/materials";
import { placedMesh } from "../harness/placedMesh";
import { addFacingSquare } from "../harness/squares";
import { flatView } from "../harness/views";
import { voidRunConfigured } from "../harness/window";

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
// A card is 400 pixels wide, so its 256 texels are drawn from level 0.
const WORLD_PER_TEXEL: float32 = 0.005;
const EYE: Vec3 = { x: 0.0, y: 0.0, z: 4.0 };
const LEVELS: uint16[] = [0xF800, 0x07E0, 0x001F, 0x001F, 0x001F];
const ONE_WHOLE: int64 = 43648;
const HIDDEN: int32 = 64;
const PATIENCE: int32 = 600;
const control: boolean = voidCaptureEnvInt("VOID_TEXTURE_BUDGET_CONTROL", 0) != 0;
const budget: int64 = control ? ONE_WHOLE * 4 : ONE_WHOLE + 4096;
const context: DrawContext =
	DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH + 2 * UNLIT_MATERIAL_UNIFORM_LENGTH);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = accepted(ForwardRenderer.create(context, BLACK), "the renderer");
let entries: ImageEntry[] = [];
let cards: NodeId3D[] = [];
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let drawn: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL texture budget: frame ${drawn}: ${message}`);
	voidCaptureExit(1);
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	for (let i = 0; i < 2; i++) {
		entries.push(loadImage(createObjectURL(Buffer.from(levelKtx2(256, LEVELS)))));
	}
}

function addCards(): void {
	for (const entry of entries) {
		const texture = accepted(
			addImageTexture(context, entry, FilterMode.Nearest, Wrap.Clamp), "a card's texture");
		let mesh: MeshData = MeshData.withUvs();
		addFacingSquare(mesh, 1.0, WHITE);
		cards.push(placedMesh(scene, Transform3D.identity(), mesh,
			unlitMaterial(context, texture, 1.0, 1.0, RenderState.defaults(), Phase.Opaque)));
	}
}

// Which level's colour the card shows: 0 red, 2 blue, -1 neither.
function shownLevel(view: CameraView): int32 {
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	const rgb = rgbOf(capturedAt(view, vec3(0.1, 0.1, 0.0), SCREEN)) as int64;
	if (channelsWithin(rgb, 255, 0, 0, 2)) { return 0; }
	return channelsWithin(rgb, 0, 0, 255, 2) ? 2 : -1;
}

function frame(): void {
	const _waiting = settleLoads();
	if (cards.length == 0) {
		if (entries.some((entry) => entry.loadState() == LoadState.Pending)) { return; }
		addCards();
	}
	const second: boolean = drawn >= HIDDEN;
	setVisible(scene, cards[0], !second);
	setVisible(scene, cards[1], second);
	const held: int64 = keepTexturesWithin(budget);
	if (refresh(scene, items) != 1) { fail("the scene does not draw one card"); }
	if (!collectLights(scene, lights).ok) { unreachable; }
	const view: CameraView = flatView(EYE, WORLD_PER_TEXEL, WIDTH, HEIGHT);
	view.writeCameraBlock(cameraValues);
	const rendered = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!rendered.ok) { fail(`forward refused: ${rendered.error.toString()}`); }
	const level: int32 = shownLevel(view);
	if (drawn < HIDDEN) {
		if (level != 0) { fail(`the card in sight shows level ${level}, not its finest`); }
		if (drawn == HIDDEN - 1 && held > budget) { fail(`${held} bytes held, over ${budget}`); }
	} else if (drawn == HIDDEN) {
		console.log(`texture budget: ${held} bytes held, the card back in sight shows level ${level}`);
		if (level != 2) { fail(`the card that was out of sight shows level ${level}, not the ones it kept`); }
	} else if (level == 0) {
		console.log(`PASS texture budget: its finest level is back after ${drawn - HIDDEN} frames`);
		voidCaptureExit(0);
	} else if (drawn > HIDDEN + PATIENCE) {
		fail("its finest level never came back");
	}
	drawn += 1;
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
