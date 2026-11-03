import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec4, vec3, translation } from "../../src/math/math3d";
import { RenderState, FilterMode } from "../../src/gpu/state";
import { beginScreenPass } from "../../src/gpu/target";
import { endPass, commit } from "../../src/gpu/door";
import { Texture, TextureError } from "../../src/gpu/texture";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";
import { Material, Phase, UniformBlock, pbrBlock } from "../../src/void3d/material";
import { PbrResponseError } from "../../src/void3d/pbrResponse";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { attachEnvironment, markChanged, setCameraPosition } from "../../src/void3d/renderer";
import { Environment, EnvironmentError } from "../../src/void3d/environment";
import { SkyMode } from "../../src/void3d/sky";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, prepareFrame, drawToScreen,
	drawToScreenScaled, recompose, setSky,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureSlotsDiffer,
	voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 160;
const HEIGHT: int32 = 120;
const TOLERANCE: int32 = 3;
const PANORAMA_BYTE: int32 = 128;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const DARK: Rgba = { red: 0.1, green: 0.1, blue: 0.1, alpha: 1.0 };
// The quad spans 2 world units: 100 pixels at this scale, centred.
const WORLD_PER_PIXEL: float32 = 0.02;
const HIDDEN: int32 = 0;
const SKY: int32 = 1;
const HALF: int32 = 2;
const KEPT: int32 = 3;
const context: DrawContext =
	DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH + PBR_MATERIAL_UNIFORM_LENGTH);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL skyScreen: stage ${stage}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, BLACK);
	if (made.ok) { return made.value; }
	unreachable;
}

function facingQuad(): MeshId {
	let data: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addQuad(
		data, vec3(-1.0, -1.0, 0.0), vec3(1.0, -1.0, 0.0), vec3(1.0, 1.0, 0.0),
		vec3(-1.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0), DARK,
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function pbrMaterial(): MaterialId {
	const key: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const values: Result<Vec<float32>, PbrResponseError> =
		pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 });
	if (!values.ok) { unreachable; }
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values.value).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		uniforms: reserved.value,
	});
	if (added.ok) { return added.value; }
	unreachable;
}

function greyPanorama(): Texture {
	const byte: uint32 = PANORAMA_BYTE as uint32;
	const pixel: uint32 = 0xFF000000 | (byte << 16) | (byte << 8) | byte;
	let pixels: Vec<uint32> = [];
	for (let i = 0; i < 64 * 32; i++) { pixels.push(pixel); }
	const made: Result<Texture, TextureError> = Texture.fromPixels(pixels, 64, 32, true);
	if (made.ok) { return made.value; }
	unreachable;
}

function init(): void {
	if (voidCaptureBackend() == 0) {
		console.log("SKIP skyScreen: this build has no readback path");
		voidCaptureExit(3);
	}
	gfxSetup();
	items.push({
		mesh: facingQuad(), material: pbrMaterial(), world: translation(0.0, 0.0, 0.0), order: 0,
	});
	const made: Result<Environment, EnvironmentError> =
		Environment.fromPanorama(greyPanorama(), 16, 32);
	if (!made.ok) { fail(`fromPanorama refused: ${made.error.toString()}`); }
	if (made.ok) { attachEnvironment(forward.core, made.value); }
	setCameraPosition(forward.core, vec3(0.0, 0.0, 4.0));
}

function writeView(width: int32, height: int32, worldPerTexel: float32): void {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0,
		nearPlane: 0.1, farPlane: 10.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: worldPerTexel, snap: false },
	};
	const view: Result<CameraView, CameraError> = camera.resolve(width, height);
	if (!view.ok) { unreachable; }
	view.value.writeCameraBlock(cameraValues);
}

function prepare(width: int32, height: int32): void {
	const drawn: Result<int32, ForwardError> =
		prepareFrame(forward, items, cameraValues, lights, width, height);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
}

function red(slot: int32, x: int32, y: int32): int32 {
	return ((voidCapturePixel(slot, x, y) >> 24) & 255) as int32;
}

function near(got: int32, want: int32): boolean {
	return Math.abs(got - want) <= TOLERANCE;
}

// The sky (or the clear where it is hidden) round the quad, the quad's dark at the centre and
// 45 pixels either side of it, and the sky 55 pixels out, where the quad has ended.
function checkFrame(slot: int32, outside: int32): void {
	const cx: int32 = WIDTH / 2;
	const cy: int32 = HEIGHT / 2;
	const corner: int32 = red(slot, 4, 4);
	const centre: int32 = red(slot, cx, cy);
	console.log(`skyScreen: stage ${stage} corner ${corner} centre ${centre} ` +
		`left ${red(slot, cx - 45, cy)} right ${red(slot, cx + 45, cy)} ` +
		`beyond ${red(slot, cx + 55, cy)}`);
	if (!near(corner, outside)) { fail(`the corner drew ${corner}, not ${outside}`); }
	if (near(centre, PANORAMA_BYTE)) { fail(`the sky drew over the quad (${centre})`); }
	for (const dx of [-45, 45]) {
		if (!near(red(slot, cx + dx, cy), centre)) { fail(`the quad does not reach ${dx}`); }
	}
	for (const dx of [-55, 55]) {
		if (!near(red(slot, cx + dx, cy), outside)) { fail(`the quad reaches past ${dx}`); }
	}
}

function present(scaled: boolean): void {
	beginScreenPass(BLACK);
	if (!scaled) {
		drawToScreen(forward);
	} else if (voidCaptureEnvInt("VOID_SKY_SCREEN_UNSCALED", 0) != 0) {
		drawToScreen(forward);
	} else {
		drawToScreenScaled(forward, WIDTH, HEIGHT, FilterMode.Nearest);
	}
	endPass();
	commit();
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (stage == HIDDEN || stage == SKY) {
		setSky(forward, stage == SKY ? SkyMode.Env : SkyMode.Hide);
		writeView(WIDTH, HEIGHT, WORLD_PER_PIXEL);
		prepare(WIDTH, HEIGHT);
		present(false);
		if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
		checkFrame(0, stage == SKY ? PANORAMA_BYTE : 0);
	} else if (stage == HALF) {
		writeView(WIDTH / 2, HEIGHT / 2, WORLD_PER_PIXEL * 2.0);
		prepare(WIDTH / 2, HEIGHT / 2);
		present(true);
		if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
		checkFrame(0, PANORAMA_BYTE);
	} else {
		if (voidCaptureEnvInt("VOID_SKY_SCREEN_MARK", 0) != 0) { markChanged(forward.core); }
		if (!recompose(forward, WIDTH / 2, HEIGHT / 2)) { fail("recompose refused the kept frame"); }
		present(true);
		if (voidCaptureGrab(1) == 0) { fail("readback failed"); }
		const differ: int32 = voidCaptureSlotsDiffer();
		if (differ != 0) { fail(`the recomposed frame differs in ${differ} pixels`); }
	}
	stage = stage + 1;
	if (stage <= KEPT) { return; }
	console.log("PASS skyScreen: the sky fills what the quad leaves, a half-size frame fills the " +
		"screen, and a recomposed frame reads back the same pixels");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
