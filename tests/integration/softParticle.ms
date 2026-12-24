// Program.SoftParticle through the forward renderer, on both simulation targets: one red particle in
// front of a far backdrop and of a nearer block that fills the picture's upper left quarter, so each
// quarter tells the scene depth it read, and a copy flipped or shifted reads the wrong one. The
// control draws the same particle hard.

import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import {
	Vec4, vec3, identity, scaling, translation, srgbToLinear, linearToSrgb,
} from "../../src/math/math3d";
import { BlendMode, FilterMode, RenderState, Wrap } from "../../src/gpu/state";
import { LoadAction, PixelFormat, endPass } from "../../src/gpu/door";
import { ColorAttachment, NO_DEPTH, RenderTarget, beginPass } from "../../src/gpu/target";
import { MeshData, addTexturedQuad } from "../../src/void3d/meshData";
import { Material, MaterialKind, Phase } from "../../src/void3d/material";
import { TextureAlpha, TextureId } from "../../src/void3d/texture";
import {
	Program, ProgramKey, VertexLayout, BILLBOARD_UNIFORM_SLOT, MATERIAL_UNIFORM_SLOT,
	UNLIT_MATERIAL_UNIFORM_LENGTH, UNLIT_MATERIAL_COLOR, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MaterialId, MeshId, addMaterial, addMeshData, addTargetTexture, addTexture,
	reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { Camera3D, CameraProjection, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { ParticleSystemAsset, SimTarget } from "../../src/particles/asset";
import { constantColor, constantCurve, rgbaColor } from "../../src/particles/curve";
import {
	ParticleSystem, ParticleSystemError, playSystem, updateSystem,
} from "../../src/particles/system";
import {
	ParticleWriter3D, addParticleStream, writeParticleStream,
} from "../../src/void3d/particleWriter";
import { softParticleBlock } from "../../src/void3d/softParticle";
import {
	ForwardRenderer, ForwardError, renderFrame, setOutlineBlend,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureExit, voidCaptureEnvInt,
} from "../capture/capture.h";
import { accepted } from "../harness/accepted";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
// Takes the outlined passes and leaves the scene's colours within a quarter of a byte.
const OUTLINED_UNSEEN: float32 = 0.001;
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const BACK: float32 = 0.4;
const TOLERANCE: float32 = 4.0;
const STEP: float64 = 1.0 / 60.0;
const FRAMES: int32 = 3;
const CAPACITY: int32 = 8;
const BLOCK_Z: float32 = -1.0;
const BACKDROP_Z: float32 = -3.0;
// VOID_SOFT_STENCIL=1: the scene depth is DepthStencil, which the copy reads.
const STENCIL: boolean = voidCaptureEnvInt("VOID_SOFT_STENCIL", 0) != 0;

enum Preset { Ldr, Hdr, Outlined }

struct Stage {
	name: string;
	z: float32;
	near: float32;
	far: float32;
	soft: boolean;
	kind: MaterialKind;
	premultiplied: boolean;
	perspective: boolean;
	preset: Preset;
}

const HALF: Stage = {
	name: "half a unit before the block, a fade of one", z: -0.5, near: 0.0, far: 1.0, soft: true,
	kind: MaterialKind.Alpha, premultiplied: false, perspective: false, preset: Preset.Ldr,
};
const STAGES: Vec<Stage> = [
	HALF,
	{ ...HALF, name: "the control: the same particle hard", soft: false },
	{ ...HALF, name: "a fade from a quarter to two and a quarter", z: -0.25, near: 0.25, far: 2.25 },
	{ ...HALF, name: "under a perspective camera", perspective: true },
	{ ...HALF, name: "behind the block, before the backdrop", z: -2.5 },
	{ ...HALF, name: "additive", kind: MaterialKind.Add },
	{ ...HALF, name: "premultiplied", premultiplied: true },
	{ ...HALF, name: "in linear light before the HDR tone map", preset: Preset.Hdr },
	{ ...HALF, name: "with the scene outlined", preset: Preset.Outlined },
];
const TARGETS: Vec<SimTarget> = [SimTarget.Cpu, SimTarget.Gpu];

const context: DrawContext = DrawContext.withGrowingUniforms(4096);
let renderers: Vec<ForwardRenderer> = [];
let writer: ParticleWriter3D = ParticleWriter3D.create();
let items: Vec<DrawItem> = [];
let straight: TextureId | null = null;
let premultiplied: TextureId | null = null;
let whiteTarget: RenderTarget = RenderTarget.unallocated(PixelFormat.Rgba8, true);
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let running: ParticleSystem | null = null;
let turn: int32 = 0;
let step: int32 = 0;
let noHdr: boolean = false;
let noGpu: boolean = false;

function stageAt(): Stage { return STAGES[turn / (TARGETS.length as int32)]; }
function targetAt(): SimTarget { return TARGETS[turn % (TARGETS.length as int32)]; }

function fail(message: string): void {
	console.log(`FAIL soft particle: ${stageAt().name} on ${targetAt().toString()}: ${message}`);
	voidCaptureExit(1);
}

function material(made: Material, slot: int32, values: Readonly<Span<float32>>): MaterialId {
	const block = reserveUniforms(context, slot, values.length as int32);
	if (!block.ok) { fail("a block was refused"); unreachable; }
	if (!writeUniforms(context, block.value, values).ok) { fail("a block's values were refused"); }
	const added = addMaterial(context, { ...made, uniforms: block.value });
	if (!added.ok) { fail(`a material was refused: ${added.error.toString()}`); unreachable; }
	return added.value;
}

function straightWhite(): TextureId {
	const added = addTexture(context, {
		pixels: [0xFFFFFFFF], width: 1, height: 1, filter: FilterMode.Nearest, wrap: Wrap.Clamp,
	});
	if (!added.ok) { fail("a texture was refused"); unreachable; }
	return added.value;
}

function premultipliedWhite(): TextureId {
	whiteTarget = RenderTarget.allocate(1, 1, PixelFormat.Rgba8, true);
	const added = addTargetTexture(
		context, whiteTarget, FilterMode.Nearest, Wrap.Clamp, TextureAlpha.Premultiplied,
	);
	if (!added.ok) { fail("a target texture was refused"); unreachable; }
	return added.value;
}

function quadMesh(): MeshId {
	let data: MeshData = MeshData.withUvs();
	const built = addTexturedQuad(
		data, vec3(-0.5, -0.5, 0.0), vec3(0.5, -0.5, 0.0), vec3(0.5, 0.5, 0.0), vec3(-0.5, 0.5, 0.0),
		vec3(0.0, 0.0, 1.0), { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 },
	);
	if (!built.ok) { unreachable; }
	const mesh = addMeshData(context, data);
	if (!mesh.ok) { unreachable; }
	return mesh.value;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	for (const preset of [Preset.Ldr, Preset.Hdr, Preset.Outlined]) {
		const made = preset == Preset.Hdr ? ForwardRenderer.createHdr(context, GREY, STENCIL) :
			ForwardRenderer.create(context, GREY, STENCIL);
		if (made.ok) {
			renderers.push(made.value);
			if (preset == Preset.Outlined) { setOutlineBlend(made.value, OUTLINED_UNSEEN); }
			continue;
		}
		if (preset != Preset.Hdr || made.error != ForwardError.HdrUnsupported) {
			fail(`a preset was refused: ${made.error.toString()}`);
		}
		noHdr = true;
		renderers.push(renderers[0]);
	}
	const white: TextureId = straightWhite();
	straight = white;
	premultiplied = premultipliedWhite();
	let grey: Vec<float32> = new Array(UNLIT_MATERIAL_UNIFORM_LENGTH);
	for (let i = 0; i < 4; i++) { grey[UNLIT_MATERIAL_COLOR + i] = i == 3 ? 1.0 : BACK; }
	const wall: MaterialId = material({
		...Material.plain(Program.UnlitTextured, RenderState.defaults(), Phase.Opaque), texture: white,
	}, MATERIAL_UNIFORM_SLOT, grey);
	const quad: MeshId = quadMesh();
	items.push({
		mesh: quad, material: wall, world: scaling(14.0, 14.0, 1.0) * translation(0.0, 0.0, BACKDROP_Z),
	});
	items.push({
		mesh: quad, material: wall, world: scaling(5.0, 5.0, 1.0) * translation(-2.5, 2.5, BLOCK_Z),
	});
}

function assetOf(at: Stage, target: SimTarget): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.simTarget = target;
	a.main.maxParticles = CAPACITY;
	a.main.startLifetime = constantCurve(10.0);
	a.main.startSpeed = constantCurve(0.0);
	a.main.startSize3D = true;
	a.main.startSizeX = constantCurve(3.0);
	a.main.startSizeY = constantCurve(2.2);
	a.main.startColor = constantColor(rgbaColor(1.0, 0.0, 0.0, 1.0));
	a.main.gravityModifier = constantCurve(0.0);
	a.emission.rateOverTime = constantCurve(0.0);
	a.emission.bursts = [{
		time: 0.0, count: constantCurve(1.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0,
	}];
	a.shape.enabled = false;
	a.renderer.softParticlesNear = at.near;
	a.renderer.softParticlesFar = at.far;
	return a;
}

function particleMaterial(at: Stage, asset: ParticleSystemAsset): MaterialId {
	if (at.premultiplied) {
		const fill: Vec<ColorAttachment> =
			[whiteTarget.asColor(LoadAction.Clear, { x: 1.0, y: 1.0, z: 1.0, w: 1.0 })];
		beginPass(fill, NO_DEPTH);
		endPass();
	}
	const texture: TextureId | null = at.premultiplied ? premultiplied : straight;
	if (texture === null) { unreachable; }
	const values = softParticleBlock(asset.renderer.softParticlesNear, asset.renderer.softParticlesFar);
	if (!values.ok) { fail(`the fade was refused: ${values.error.toString()}`); unreachable; }
	const program: Program = at.soft ? Program.SoftParticle : Program.ParticleVisual;
	const kind: Material = Material.ofKind(program, at.kind);
	const drawn: Material = at.premultiplied ? {
		...kind, program: ProgramKey.of(program).withPremultiplied(),
		pass: kind.pass.withBlendMode(BlendMode.AlphaAdd),
	} : kind;
	return material({ ...drawn, texture: texture }, BILLBOARD_UNIFORM_SLOT, values.value);
}

// Whether this turn's system runs here; a device with no compute has no GPU target.
function open(): boolean {
	const at: Stage = stageAt();
	const asset: ParticleSystemAsset = assetOf(at, targetAt());
	const created = ParticleSystem.create(asset, 5);
	if (!created.ok) {
		if (created.error != ParticleSystemError.GpuTargetWithoutCompute) {
			fail(`create refused: ${created.error.toString()}`);
		}
		noGpu = true;
		return false;
	}
	let sys = created.value;
	sys.clock.fixedStep = STEP;
	const stream = addParticleStream(context, sys, VertexLayout.ParticleVisual);
	if (!stream.ok) { fail("the stream was refused"); unreachable; }
	while (items.length > 2) { items.pop(); }
	items.push({ mesh: stream.value, material: particleMaterial(at, asset), world: identity() });
	playSystem(sys, translation(0.0, 0.0, at.z));
	running = sys;
	return true;
}

function viewOf(at: Stage): CameraView {
	const orthographic: CameraProjection =
		{ kind: ProjectionKind.Orthographic, worldPerTexel: 0.02, snap: false };
	const perspective: CameraProjection = { kind: ProjectionKind.Perspective, fovY: 1.0 };
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 20.0,
		projection: at.perspective ? perspective : orthographic,
	};
	return accepted(camera.resolve(WIDTH, HEIGHT), "the camera");
}

// How much of the particle shows over a surface at `sceneZ`: none of it behind one, and URP's rule
// before one.
function shownOver(at: Stage, sceneZ: float32): float32 {
	const gap: float32 = at.z - sceneZ;
	if (gap < 0.0) { return 0.0; }
	if (!at.soft) { return 1.0; }
	return Math.max(0.0, Math.min(1.0, (gap - at.near) / (at.far - at.near)));
}

function blended(at: Stage, back: float32, tint: float32, shown: float32): float32 {
	if (at.kind == MaterialKind.Add) { return Math.min(255.0, back + tint * 255.0 * shown); }
	if (at.preset == Preset.Hdr) {
		return linearToSrgb(srgbToLinear(tint) * shown + srgbToLinear(back / 255.0) * (1.0 - shown)) * 255.0;
	}
	return tint * 255.0 * shown + back * (1.0 - shown);
}

function byteAt(view: CameraView, x: float32, y: float32, z: float32, shift: int64): float32 {
	const point = view.project(vec3(x, y, z), SCREEN, true);
	const pixel: int64 = voidCapturePixel(0, point.x as int32, point.y as int32);
	if (pixel < 0) { fail("a readback pixel is missing"); }
	return ((pixel >> shift) & 255) as float32;
}

function check(at: Stage, view: CameraView): void {
	const back: float32 = byteAt(view, 0.0, -1.7, at.z, 16);
	if (Math.abs(back - BACK * 255.0) > TOLERANCE) { fail(`the backdrop drew ${back}`); }
	let line: string = "";
	for (const x of [-1.0, 1.0]) {
		for (const y of [0.75, -0.75]) {
			const overBlock: boolean = x < 0.0 && y > 0.0;
			const shown: float32 = shownOver(at, overBlock ? BLOCK_Z : BACKDROP_Z);
			const red: float32 = byteAt(view, x as float32, y as float32, at.z, 24);
			const green: float32 = byteAt(view, x as float32, y as float32, at.z, 16);
			const wantRed: float32 = blended(at, back, 1.0, shown);
			const wantGreen: float32 = blended(at, back, 0.0, shown);
			if (Math.abs(red - wantRed) > TOLERANCE || Math.abs(green - wantGreen) > TOLERANCE) {
				fail(`at (${x}, ${y}) red ${red} green ${green}, not ${wantRed} and ${wantGreen}`);
			}
			line = `${line} ${red}/${green}`;
		}
	}
	console.log(`soft particle: ${at.name} on ${targetAt().toString()}: red/green${line}`);
}

function finish(): void {
	const skipped: string = (STENCIL ? " (DepthStencil scene depth)" : "") +
		(noHdr ? " (HDR skipped: no renderable Rgba16f)" : "") +
		(noGpu ? " (GPU target skipped: no compute)" : "");
	console.log("PASS soft particle: the fade follows the eye depth between the particle and the " +
		`opaque scene behind each pixel, on both simulation targets${skipped}`);
	voidCaptureExit(0);
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	while (step == 0) {
		if (turn == (STAGES.length * TARGETS.length) as int32) { finish(); return; }
		if (!(noHdr && stageAt().preset == Preset.Hdr) && open()) { break; }
		turn = turn + 1;
	}
	const at: Stage = stageAt();
	const held: ParticleSystem | null = running;
	if (held === null) { unreachable; }
	let sys: ParticleSystem = held;
	if (!updateSystem(sys, STEP, translation(0.0, 0.0, at.z)).ok) { fail("the update was refused"); }
	const written = writeParticleStream(
		context, items[2].mesh, writer, sys, vec3(0.0, 0.0, 4.0), vec3(0.0, 0.0, -1.0),
	);
	if (!written.ok) { fail(`the write was refused: ${written.error.toString()}`); }
	running = sys;
	const view: CameraView = viewOf(at);
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(renderers[at.preset as int32], items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	step = step + 1;
	if (step < FRAMES) { return; }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	check(at, view);
	step = 0;
	turn = turn + 1;
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
