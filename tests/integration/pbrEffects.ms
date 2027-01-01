// Heaps' surface effects over a pbr card (surfaceEffects.ms), each beside a stock card that shows the
// same: a sheet's second frame beside that frame, a keyed and a dissolved half beside half a card,
// colour and shadow. Then a card an app's segments light: each of its lights and the ambient replaced by
// a colour of theirs. VOID_PBR_EFFECTS_CONTROL=1 leaves every effect off and the lights Void's.
import "../../src/test/everyRow";
import { gfxSetup } from "../../src/host/gpu";
import { Vec4f, mix, vec4f } from "../../src/shader/std";
import { AmbientIncoming, PbrLightIncoming } from "../../src/void3d/shader3d";
import { Vec3, Vec4, linearToSrgb, vec3 } from "../../src/math/math3d";
import {
	Material, MaterialKind, ShadowCasting, pbrBlock, withSegments, withSegmentTextures,
} from "../../src/void3d/material";
import { appMaterial, blockSlot } from "../../src/void3d/appMaterial";
import {
	SurfaceEffects, colorDissolveEdge, dissolveSurface, fadeWithDistance, keyOutColor, noSurfaceEffects,
	playFlipbook,
} from "../../src/void3d/surfaceEffects";
import { MeshData, Rgba, addTexturedQuad } from "../../src/void3d/meshData";
import { TextureId } from "../../src/void3d/texture";
import {
	Program, ProgramKey, MATERIAL_ALPHA_KILL, MATERIAL_UNIFORM_LENGTH, PBR_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MaterialId, addMaterial, reserveBlock, writeBlock,
} from "../../src/void3d/draw";
import {
	Scene3D, Transform3D, NodeId3D, NO_NODE_ID, setAmbient, setVisible, refresh, collectLights,
} from "../../src/void3d/scene";
import { CameraView } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { attachShadow, setCameraPosition, setElapsedTime } from "../../src/void3d/renderer";
import { DirShadowMap, DIR_SHADOW_UNIFORM_LENGTH } from "../../src/void3d/dirShadowMap";
import { ForwardRenderer, FORWARD_UNIFORM_LENGTH, renderFrame } from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureSlotsDiffer, voidCaptureEnvInt,
	voidCaptureExit,
} from "../capture/capture.h";
import { channelOf, channelsWithin, rgbOf } from "../capture/pixels";
import { accepted } from "../harness/accepted";
import { materialBlock } from "../harness/materialBlock";
import { placedMesh } from "../harness/placedMesh";
import { addFloorSquare } from "../harness/squares";
import { addSunToward } from "../harness/sun";
import { texelRow } from "../harness/texels";
import { tiltedView } from "../harness/views";
import { voidRunConfigured } from "../harness/window";

appMaterial(effectFamily, [
	"litTexturedPbrShadowed", "litTexturedPbrCutoutShadowed", "litTexturedPbr", "shadowLitTextured",
	"shadowLitTexturedPbrCutout",
], [playFlipbook, keyOutColor, dissolveSurface, colorDissolveEdge, fadeWithDistance]);

struct GlowBlock {
	lightGlow: Vec4f;
	ambientGlow: Vec4f;
}

struct GlowBindings {
	glowParams: GlowBlock;
}

function flatLight(light: PbrLightIncoming, b: GlowBindings): PbrLightIncoming {
	return {
		normal: light.normal, position: light.position, albedo: light.albedo, metalness: light.metalness,
		roughness: light.roughness, view: light.view, direction: light.direction, radiance: light.radiance,
		attenuation: light.attenuation, light: mix(light.light, b.glowParams.lightGlow.rgb, b.glowParams.lightGlow.a),
	};
}

function flatAmbient(ambient: AmbientIncoming, b: GlowBindings): AmbientIncoming {
	return {
		normal: ambient.normal, position: ambient.position, albedo: ambient.albedo,
		light: mix(ambient.light, b.glowParams.ambientGlow.rgb, b.glowParams.ambientGlow.a),
	};
}

appMaterial(glowFamily, ["litTexturedPbrShadowed", "litTexturedPbr", "shadowLitTextured"], [flatLight, flatAmbient]);

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const EYE: Vec3 = { x: 0.0, y: 4.0, z: 4.0 };
const KEPT: Vec3 = { x: 0.31, y: 1.0, z: 0.07 };
const CUT: Vec3 = { x: -0.31, y: 1.0, z: 0.07 };
const GREEN_TEXEL: uint32 = 0xFF20C040;
const RED_TEXEL: uint32 = 0xFF0000FF;
const DARK_TEXEL: uint32 = 0xFF333333;
const BRIGHT_TEXEL: uint32 = 0xFFCCCCCC;
const EDGE_BLUE: uint32 = 0x0000FF;

const WHOLE: int32 = 0;
const FLIPBOOK: int32 = 1;
const HALF: int32 = 2;
const KEYED: int32 = 3;
const DISSOLVED: int32 = 4;
const EDGED: int32 = 5;
const FADED: int32 = 6;
const GLOWING: int32 = 7;
const NAMES: Vec<string> =
	["whole", "flipbook", "half", "keyed", "dissolved", "edged", "faded", "glowing"];

const control: boolean = voidCaptureEnvInt("VOID_PBR_EFFECTS_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + DIR_SHADOW_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH +
	8 * PBR_MATERIAL_UNIFORM_LENGTH + 5 * 24 + 8,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = accepted(ForwardRenderer.create(context, GREY), "the renderer");
const fadeRange: Vec4f = vec4f(0.0, 2.0 * (KEPT - EYE).length(), 0.0, 0.0);
let cards: Vec<NodeId3D> = [];
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;
let fill: NodeId3D = NO_NODE_ID;
let ground: uint32 = 0;
let card: uint32 = 0;

function fail(message: string): void {
	console.log(`FAIL pbr effects: ${NAMES[stage]}: ${message}`);
	failures = failures + 1;
}

function pbrCard(kind: MaterialKind, texture: TextureId): Material {
	const lit: Material = Material.ofKind(Program.LitTextured, kind);
	const key: ProgramKey = lit.program.withPbr();
	let values = accepted(
		pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 }), "a card's values");
	if (key.cutout) { values[MATERIAL_ALPHA_KILL] = 0.5; }
	return { ...lit, program: key, texture: texture, uniforms: materialBlock(context, values) };
}

function effected(material: Material, effects: SurfaceEffects, noise: TextureId): MaterialId {
	const block = accepted(
		reserveBlock<SurfaceEffects>(context, effectFamily.blockSlot()), "the effects' block");
	const shown: SurfaceEffects = control ? noSurfaceEffects() : effects;
	const _written = accepted(writeBlock<SurfaceEffects>(context, block, shown), "the effects");
	return accepted(addMaterial(context,
		material.withSegments(effectFamily, block.block).withSegmentTextures([noise])), "a card");
}

// The sun gives linear green 0.25 and the second sun as much again, over an ambient of none.
function glowing(material: Material): MaterialId {
	const block = accepted(reserveBlock<GlowBlock>(context, glowFamily.blockSlot()), "the glow's block");
	const taken: float32 = control ? 0.0 : 1.0;
	const _written = accepted(writeBlock<GlowBlock>(context, block, {
		lightGlow: vec4f(0.0, 0.25, 0.0, taken), ambientGlow: vec4f(0.0, 0.0, 0.0, taken),
	}), "the glow");
	return accepted(addMaterial(context, material.withSegments(glowFamily, block.block)), "a card");
}

function addCard(from: float32, material: MaterialId): void {
	let mesh: MeshData = MeshData.withUvs();
	const _quad = accepted(addTexturedQuad(mesh, vec3(from, 1.0, 0.6), vec3(1.2, 1.0, 0.6),
		vec3(1.2, 1.0, -0.6), vec3(from, 1.0, -0.6), vec3(0.0, 1.0, 0.0), WHITE), "a card's quad");
	cards.push(placedMesh(scene, Transform3D.identity(), mesh, material));
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	let floor: MeshData = MeshData.empty();
	addFloorSquare(floor, 3.0, 0.0, WHITE);
	const _floor: NodeId3D = placedMesh(scene, Transform3D.identity(), floor, accepted(addMaterial(context, {
		...Material.ofKind(Program.Lit, MaterialKind.Opaque).withShadows(ShadowCasting.On, true),
		uniforms: materialBlock(context, [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]),
	}), "the floor"));
	const green: TextureId = texelRow(context, [GREEN_TEXEL]);
	const sheet: TextureId = texelRow(context, [RED_TEXEL, GREEN_TEXEL]);
	const noise: TextureId = texelRow(context, [DARK_TEXEL, BRIGHT_TEXEL]);
	const none: SurfaceEffects = noSurfaceEffects();
	const opaque = MaterialKind.Opaque;
	addCard(-1.2, accepted(addMaterial(context, pbrCard(opaque, green)), "a card"));
	addCard(-1.2, effected(pbrCard(opaque, sheet),
		{ ...none, flipbookGrid: vec4f(2.0, 1.0, 2.0, 1.0) }, noise));
	addCard(0.0, accepted(addMaterial(context, pbrCard(opaque, green)), "a card"));
	addCard(-1.2, effected(pbrCard(MaterialKind.AlphaKill, sheet),
		{ ...none, colorKey: vec4f(1.0, 0.0, 0.0, 1.0) }, noise));
	addCard(-1.2, effected(pbrCard(opaque, green), { ...none, dissolve: vec4f(0.5, 0.0, 0.0, 0.0) }, noise));
	addCard(-1.2, effected(pbrCard(opaque, green), {
		...none, dissolve: vec4f(0.5, 0.5, 0.0, 0.0), dissolveEdge: vec4f(0.0, 0.0, 1.0, 1.0),
	}, noise));
	addCard(-1.2, effected(pbrCard(MaterialKind.Alpha, green).withShadows(ShadowCasting.Off, false),
		{ ...none, distanceFade: fadeRange }, noise));
	addCard(-1.2, glowing(pbrCard(opaque, green)));
	const _sun: NodeId3D = addSunToward(scene, vec3(-1.0, -2.0, 0.0).normalized(), 1.0);
	setAmbient(scene, vec3(0.3, 0.3, 0.3));
	fill = addSunToward(scene, vec3(1.0, -2.0, 0.0).normalized(), 0.5);
	setVisible(scene, fill, false);
	attachShadow(forward.core, accepted(DirShadowMap.create(context, 512), "the shadow map"));
	setCameraPosition(forward.core, EYE);
	setElapsedTime(forward.core, 1.0);
}

function rgbAt(view: CameraView, slot: int32, point: Vec3): uint32 {
	const at: Vec3 = view.project(point, SCREEN);
	return rgbOf(voidCapturePixel(slot, at.x as int32, at.y as int32));
}

// How far `drawn` lies from `from` mixed half way to `to`, in the channel that is off most.
function offHalf(drawn: uint32, from: uint32, to: uint32): float64 {
	let worst: float64 = 0.0;
	for (let shift: uint32 = 0; shift < 24; shift += 8) {
		const half = (channelOf(from, shift) + channelOf(to, shift)) as float64 * 0.5;
		worst = Math.max(worst, Math.abs(channelOf(drawn, shift) as float64 - half));
	}
	return worst;
}

function check(view: CameraView): void {
	const oracle: boolean = stage == WHOLE || stage == HALF;
	if (voidCaptureGrab(oracle ? 0 : 1) == 0) { fail("readback failed"); }
	const kept: uint32 = rgbAt(view, oracle ? 0 : 1, KEPT);
	const cut: uint32 = rgbAt(view, oracle ? 0 : 1, CUT);
	console.log(`pbr effects: ${NAMES[stage]}: right ${kept}, left ${cut}`);
	match (stage) {
		WHOLE => { card = kept; },
		HALF => {
			ground = cut;
			if (ground == card) { fail("the ground looks like the card"); }
		},
		FLIPBOOK | KEYED | DISSOLVED => {
			const differ: int32 = voidCaptureSlotsDiffer();
			if (differ != 0) { fail(`${differ} pixels differ from the stock card`); }
		},
		EDGED => {
			if (kept != EDGE_BLUE) { fail(`the edge drew ${kept}, not its blue`); }
			if (cut != ground) { fail(`the dissolved side drew ${cut}, not the ground's ${ground}`); }
		},
		GLOWING => {
			const want: float32 = Math.round(linearToSrgb(0.5) * 255.0) as float32;
			if (!channelsWithin(kept, 0, want as int64, 0, 1)) { fail(`its two lights gave ${kept}, not green ${want}`); }
		},
		_ => {
			const off: float64 = offHalf(kept, ground, card);
			if (off > 3.0) { fail(`half way through the fade drew ${kept}, ${off} off the mix`); }
		},
	}
}

function frame(): void {
	for (let i = 0; i < cards.length; i++) { setVisible(scene, cards[i], i == stage); }
	setVisible(scene, fill, stage == GLOWING);
	if (refresh(scene, items) != 2) { fail("the scene does not draw its ground and a card"); }
	if (!collectLights(scene, lights).ok) { unreachable; }
	const view: CameraView = tiltedView(EYE, 0.02, WIDTH, HEIGHT);
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	check(view);
	stage = stage + 1;
	if (stage < (NAMES.length as int32)) { return; }
	if (failures > 0) { voidCaptureExit(1); }
	console.log("PASS pbr effects: each effect over a pbr card is the stock card that shows the same, and an app lights one");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
