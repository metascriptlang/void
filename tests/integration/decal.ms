import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import {
	Vec3, Vec4, vec3, scaling, rotationX, translation, srgbToLinear, linearToSrgb,
} from "../../src/math/math3d";
import { RenderState, FilterMode, Wrap } from "../../src/gpu/state";
import { MeshData, MeshError, Rgba, addQuad, addTexturedQuad } from "../../src/void3d/meshData";
import { Material, MaterialKind, Phase, UniformBlock } from "../../src/void3d/material";
import { TextureData, TextureId, TextureUploadError } from "../../src/void3d/texture";
import {
	Program, MATERIAL_UNIFORM_SLOT, UNLIT_MATERIAL_UNIFORM_LENGTH, UNLIT_MATERIAL_COLOR,
	DECAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError, NO_MESH,
	addMeshData, addMaterial, addTexture, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { DecalOverlay, DecalError, DecalPass, decalBlock } from "../../src/void3d/decal";
import { setExposure } from "../../src/void3d/renderer";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, FORWARD_HDR_UNIFORM_LENGTH, renderFrame,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureExit, voidCaptureEnvInt,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const TOLERANCE: float32 = 3.0;
const BACK: float32 = 0.4;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const RED: Rgba = { red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0 };
const BACKDROP_Z: float32 = -1.0;
const HALF: float32 = 0.5;
const NORMAL_FADE_START: float32 = 0.25;
const NORMAL_FADE_END: float32 = 0.75;
const HALF_TURN: float32 = 1.5707963;
// VOID_DECAL_STENCIL=1: the renderers draw into a DepthStencil scene depth, which the decal samples.
const STENCIL: boolean = voidCaptureEnvInt("VOID_DECAL_STENCIL", 0) != 0;

// Each stage's box: its centre's z, its depth, whether it is turned to project along -y, and the
// fade its backdrop pixel takes; its decal: the red of its tint, its alpha (the tint's red under
// AUTO_ALPHA, else the texel's 1), its fadeStart, its normal fade and its pass; and the frame's
// exposure and target. A half red tells the passes apart under an exposure of two: before the
// tone map it is exposed with the backdrop, after it the byte stays 127.5. The backdrop faces the
// camera, along an upright box's z and across a turned one's, which the normal fade halves.
struct Stage {
	centerZ: float32;
	depth: float32;
	turned: boolean;
	fade: float32;
	red: float32;
	autoAlpha: boolean;
	fadeStart: float32;
	normalFade: boolean;
	pass: DecalPass;
	multiplier: float32;
	hdr: boolean;
	name: string;
	// An unlit half-red quad in this tone-map phase at `quadZ`, drawn in place of the decal.
	phase: Phase | null;
	quadZ: float32;
	// A fully transparent Alpha quad drawn between the camera and the box, as a sprite over a
	// decal: its blend leaves the colour, and the depth it would write moves the surface the
	// decal reads out of the box.
	veiled: boolean;
}

const OUTSIDE: Stage = {
	centerZ: BACKDROP_Z, depth: 4.0, turned: false, fade: 1.0, red: 1.0, autoAlpha: true,
	fadeStart: 0.0, normalFade: false, pass: DecalPass.BeforeToneMap, multiplier: 1.0,
	hdr: false, name: "camera outside the box", phase: null, quadZ: 0.0, veiled: false,
};
const BEFORE: Stage = {
	...OUTSIDE, red: HALF, autoAlpha: false, multiplier: 2.0,
	name: "before the tone map, exposed",
};
const AFTER: Stage = { ...BEFORE, pass: DecalPass.AfterToneMap, name: "after the tone map, as is" };

const TONE: Stage = {
	...BEFORE, phase: Phase.BeforeToneMap, name: "an item before the tone map, exposed",
};

const STAGES: Vec<Stage> = [
	OUTSIDE,
	{ ...OUTSIDE, depth: 12.0, name: "camera inside the box" },
	{ ...OUTSIDE, centerZ: -1.5, fade: 0.75, name: "backdrop off the box's centre" },
	{ ...OUTSIDE, veiled: true, name: "under a transparent alpha quad in front of the box" },
	BEFORE,
	AFTER,
	{ ...BEFORE, hdr: true, name: "before the HDR tone map, exposed" },
	{ ...AFTER, hdr: true, name: "after the HDR tone map, as is" },
	{ ...OUTSIDE, normalFade: true, name: "the normal fade along the box's z" },
	{
		...OUTSIDE, turned: true, fade: 0.5, fadeStart: 0.5, normalFade: true,
		name: "the normal fade across the box's z",
	},
	TONE,
	{ ...TONE, phase: Phase.AfterToneMap, name: "an item after the tone map, as is" },
	{ ...TONE, phase: Phase.Overlay, name: "an overlay item, as is" },
	{ ...TONE, quadZ: -2.0, name: "an item behind the scene depth stays hidden" },
	{ ...TONE, hdr: true, name: "an item before the HDR tone map, exposed" },
	{
		...TONE, hdr: true, phase: Phase.AfterToneMap, name: "an item after the HDR tone map, as is",
	},
	{ ...TONE, hdr: true, quadZ: -2.0, name: "an item behind the scene depth stays hidden, HDR" },
];

function toneStages(): int32 {
	let count: int32 = 0;
	for (const at of STAGES) { if (at.phase !== null) { count = count + 1; } }
	return count;
}

const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + FORWARD_HDR_UNIFORM_LENGTH +
		(2 + toneStages()) * UNLIT_MATERIAL_UNIFORM_LENGTH +
		(STAGES.length as int32) * DECAL_UNIFORM_LENGTH,
);
const forward: ForwardRenderer = makeForward();
let hdrForward: ForwardRenderer | null = null;
let decals: Vec<MaterialId> = [];
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let box: MeshId = NO_MESH;
let veil: DrawItem | null = null;
let hdrSkipped: boolean = false;

function fail(message: string): void {
	console.log(`FAIL decal: stage ${stage}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY, STENCIL);
	if (made.ok) { return made.value; }
	unreachable;
}

function upload(data: MeshData): MeshId {
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function unitQuad(): MeshId {
	let data: MeshData = MeshData.withUvs();
	const built: Result<int32, MeshError> = addTexturedQuad(
		data, vec3(-0.5, -0.5, 0.0), vec3(0.5, -0.5, 0.0), vec3(0.5, 0.5, 0.0),
		vec3(-0.5, 0.5, 0.0), vec3(0.0, 0.0, 1.0), WHITE,
	);
	if (!built.ok) { unreachable; }
	return upload(data);
}

function face(ref data: MeshData, a: Vec3, b: Vec3, c: Vec3, d: Vec3, normal: Vec3): void {
	if (!addQuad(data, a, b, c, d, normal, WHITE).ok) { unreachable; }
}

// h3d.prim.Cube centred: the unit box a decal's world scales, every face wound outward.
function unitBox(): MeshId {
	let data: MeshData = MeshData.empty();
	const lo: float32 = -0.5;
	const hi: float32 = 0.5;
	face(data, vec3(lo, lo, hi), vec3(hi, lo, hi), vec3(hi, hi, hi), vec3(lo, hi, hi),
		vec3(0.0, 0.0, 1.0));
	face(data, vec3(hi, lo, lo), vec3(lo, lo, lo), vec3(lo, hi, lo), vec3(hi, hi, lo),
		vec3(0.0, 0.0, -1.0));
	face(data, vec3(hi, lo, hi), vec3(hi, lo, lo), vec3(hi, hi, lo), vec3(hi, hi, hi),
		vec3(1.0, 0.0, 0.0));
	face(data, vec3(lo, lo, lo), vec3(lo, lo, hi), vec3(lo, hi, hi), vec3(lo, hi, lo),
		vec3(-1.0, 0.0, 0.0));
	face(data, vec3(lo, hi, hi), vec3(hi, hi, hi), vec3(hi, hi, lo), vec3(lo, hi, lo),
		vec3(0.0, 1.0, 0.0));
	face(data, vec3(lo, lo, lo), vec3(hi, lo, lo), vec3(hi, lo, hi), vec3(lo, lo, hi),
		vec3(0.0, -1.0, 0.0));
	return upload(data);
}

function white(): TextureId {
	let data: TextureData = {
		pixels: [0xFFFFFFFF], width: 1, height: 1, filter: FilterMode.Nearest, wrap: Wrap.Clamp,
	};
	const uploaded: Result<TextureId, TextureUploadError> = addTexture(context, data);
	if (uploaded.ok) { return uploaded.value; }
	unreachable;
}

function reserved(length: int32, values: Readonly<Span<float32>>): UniformBlock {
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, length);
	if (!block.ok) { unreachable; }
	if (!writeUniforms(context, block.value, values).ok) { unreachable; }
	return block.value;
}

function added(material: Material): MaterialId {
	const id: Result<MaterialId, MaterialError> = addMaterial(context, material);
	if (id.ok) { return id.value; }
	fail(`a material was refused: ${id.error.toString()}`);
	unreachable;
}

function backdrop(texture: TextureId): MaterialId {
	let values: Vec<float32> = new Array(UNLIT_MATERIAL_UNIFORM_LENGTH);
	for (let i = 0; i < 4; i++) { values[UNLIT_MATERIAL_COLOR + i] = i == 3 ? 1.0 : BACK; }
	return added({
		...Material.plain(Program.UnlitTextured, RenderState.defaults(), Phase.Opaque),
		texture: texture, uniforms: reserved(UNLIT_MATERIAL_UNIFORM_LENGTH, values),
	});
}

function toneItem(texture: TextureId, at: Stage, phase: Phase): MaterialId {
	let values: Vec<float32> = new Array(UNLIT_MATERIAL_UNIFORM_LENGTH);
	values[UNLIT_MATERIAL_COLOR] = at.red;
	values[UNLIT_MATERIAL_COLOR + 3] = 1.0;
	return added({
		...Material.plain(Program.UnlitTextured, RenderState.defaults(), phase),
		texture: texture, uniforms: reserved(UNLIT_MATERIAL_UNIFORM_LENGTH, values),
	});
}

// Material.ofKind's pass for Alpha, unchanged, with a colour of alpha 0.
function veilMaterial(texture: TextureId): MaterialId {
	const values: Vec<float32> = new Array(UNLIT_MATERIAL_UNIFORM_LENGTH);
	return added({
		...Material.ofKind(Program.UnlitTextured, MaterialKind.Alpha), texture: texture,
		uniforms: reserved(UNLIT_MATERIAL_UNIFORM_LENGTH, values),
	});
}

function decal(texture: TextureId, at: Stage): MaterialId {
	const overlay: DecalOverlay = {
		...DecalOverlay.defaults(), color: { ...RED, red: at.red }, autoAlpha: at.autoAlpha,
		fadeStart: at.fadeStart, normalFade: at.normalFade,
		normalFadeStart: NORMAL_FADE_START, normalFadeEnd: NORMAL_FADE_END,
	};
	const block: Result<Vec<float32>, DecalError> = decalBlock(overlay, at.pass);
	if (!block.ok) { unreachable; }
	return added({
		...Material.decal(at.pass), texture: texture,
		uniforms: reserved(DECAL_UNIFORM_LENGTH, block.value),
	});
}

// An HDR stage on a device with no renderable Rgba16f (WebGL2 without EXT_color_buffer_float) is
// skipped, and the PASS line says so.
function makeHdr(): void {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.createHdr(context, GREY, STENCIL);
	if (made.ok) {
		hdrForward = made.value;
		return;
	}
	if (made.error != ForwardError.HdrUnsupported) {
		fail(`createHdr refused: ${made.error.toString()}`);
	}
	hdrSkipped = true;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	makeHdr();
	const texture: TextureId = white();
	for (const at of STAGES) {
		const phase: Phase | null = at.phase;
		decals.push(phase === null ? decal(texture, at) : toneItem(texture, at, phase));
	}
	items.push({
		mesh: unitQuad(), material: backdrop(texture),
		world: scaling(8.0, 8.0, 1.0) * translation(0.0, 0.0, BACKDROP_Z), order: 0,
	});
	box = unitBox();
	veil = {
		mesh: items[0].mesh, material: veilMaterial(texture),
		world: scaling(3.0, 3.0, 1.0) * translation(0.0, 0.0, 1.5), order: 0,
	};
	items.push({
		mesh: box, material: decals[0], world: scaling(1.0, 1.0, 1.0), order: 0,
	});
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0,
		nearPlane: 0.1, farPlane: 20.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false,
		},
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function channel(x: int32, y: int32, shift: int64): float32 {
	return ((voidCapturePixel(0, x, y) >> shift) & 255) as float32;
}

function expectAt(x: int32, y: int32, red: float32, green: float32, what: string): void {
	const gotRed: float32 = channel(x, y, 24);
	const gotGreen: float32 = channel(x, y, 16);
	if (Math.abs(gotRed - red) > TOLERANCE || Math.abs(gotGreen - green) > TOLERANCE) {
		fail(`${what} at (${x}, ${y}) drew red ${gotRed} green ${gotGreen}, ` +
			`not ${red} and ${green}`);
	}
}

// The decal's red byte: exposed and encoded as the backdrop is before the tone map, as is after.
function decalRed(at: Stage): float32 {
	if (at.pass == DecalPass.AfterToneMap) { return at.red * 255.0; }
	return Math.min(linearToSrgb(srgbToLinear(at.red) * at.multiplier), 1.0) * 255.0;
}

// The box spans two world units across, 100 texels about the centre; the backdrop is the same
// grey everywhere, so the pixel outside the box gives the byte the decal blends over.
// The quad's centre: exposed with the backdrop before the tone map, as is after it, and green 0
// where it draws; behind the backdrop the depth test hides it and the centre keeps the backdrop.
function checkTone(at: Stage): void {
	const back: float32 = channel(20, 20, 16);
	if (back < 20.0) { fail(`the backdrop drew ${back}, too dark to see a blend over`); }
	expectAt(20, 20, back, back, "outside the quad");
	const hidden: boolean = at.quadZ < BACKDROP_Z;
	const phase: Phase | null = at.phase;
	if (phase === null) { unreachable; }
	const red: float32 = hidden ? back :
		(phase == Phase.BeforeToneMap ? decalRed({ ...at, pass: DecalPass.BeforeToneMap }) :
			at.red * 255.0);
	expectAt(WIDTH / 2, HEIGHT / 2, red, hidden ? back : 0.0, "the quad's centre");
	console.log(`decal: ${at.name}: backdrop ${back}, centre red ${channel(160, 120, 24)} ` +
		`(want ${red})`);
}

function check(at: Stage): void {
	const back: float32 = channel(20, 20, 16);
	if (back < 20.0) { fail(`the backdrop drew ${back}, too dark to see a blend over`); }
	expectAt(20, 20, back, back, "outside the box");
	expectAt(WIDTH / 2 + 60, HEIGHT / 2, back, back, "beside the box");
	const red: float32 = decalRed(at) * at.fade + back * (1.0 - at.fade);
	const green: float32 = back * (1.0 - at.fade);
	expectAt(WIDTH / 2, HEIGHT / 2, red, green, "the box's centre");
	expectAt(WIDTH / 2 - 45, HEIGHT / 2 + 45, red, green, "the box's corner");
	console.log(`decal: ${at.name}: backdrop ${back}, inside red ${channel(160, 120, 24)} ` +
		`(want ${red})`);
}

function rendererOf(at: Stage): ForwardRenderer {
	if (!at.hdr) { return forward; }
	const made: ForwardRenderer | null = hdrForward;
	if (made !== null) { return made; }
	unreachable;
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	while (stage < (STAGES.length as int32) && STAGES[stage].hdr && hdrSkipped) {
		stage = stage + 1;
	}
	if (stage < (STAGES.length as int32)) {
		const at: Stage = STAGES[stage];
		items[1] = at.phase === null ? {
			...items[1], mesh: box, material: decals[stage],
			world: scaling(2.0, 2.0, at.depth) * rotationX(at.turned ? HALF_TURN : 0.0) *
				translation(0.0, 0.0, at.centerZ),
		} : {
			...items[1], mesh: items[0].mesh, material: decals[stage],
			world: scaling(2.0, 2.0, 1.0) * translation(0.0, 0.0, at.quadZ),
		};
		const view: CameraView = viewOf();
		view.writeCameraBlock(cameraValues);
		const renderer: ForwardRenderer = rendererOf(at);
		setExposure(renderer.core, Math.log(at.multiplier) as float32);
		const veiled: DrawItem | null = at.veiled ? veil : null;
		let shown: Vec<DrawItem> = veiled === null ? items : [items[0], items[1], veiled];
		const drawn: Result<int32, ForwardError> =
			renderFrame(renderer, shown, cameraValues, lights, WIDTH, HEIGHT);
		if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
		if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
		if (at.phase === null) { check(at); } else { checkTone(at); }
		stage = stage + 1;
		return;
	}
	const skipped: string = (STENCIL ? " (DepthStencil scene depth)" : "") +
		(hdrSkipped ? " (HDR stages skipped: no renderable Rgba16f)" : "");
	console.log("PASS decal: the box tints the backdrop under it from outside and inside, " +
		"fades by the depth it reads and the surface's normal, leaves the rest alone, and goes " +
		`through the tone map only before it${skipped}`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
