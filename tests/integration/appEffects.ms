import { gfxSetup } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { Compare, Face, RenderState } from "../../src/gpu/state";
import { shaderProgram } from "../../src/shader/program";
import {
	Sampler, Texture2d, Vec4f, binding, sampleType, textureLoad, textureSampleLevel, vec2f, vec2i, vec4f,
	textureDimensions,
} from "../../src/shader/std";
import { PostInput, fullscreenVs } from "../../src/void3d/post3d";
import { Material, Phase } from "../../src/void3d/material";
import { MeshData, Rgba, addQuad } from "../../src/void3d/meshData";
import {
	Program, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MaterialId, addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { Scene3D, Transform3D, addMeshNode, setAmbient, refresh, collectLights } from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import { BloomCompositeMode, BloomSettings } from "../../src/void3d/bloom";
import { BLOOM_EFFECT, EffectStep, OUTLINE_EFFECT, ScreenEffect } from "../../src/void3d/screenEffect";
import { ForwardOutlineSettings } from "../../src/void3d/forwardOutline";
import {
	ForwardRenderer, FORWARD_HDR_UNIFORM_LENGTH, FORWARD_OUTLINE_UNIFORM_LENGTH, closeForward,
	renderFrame, setBloom, setEffects, setFxaa, setOutlineBlend, setOutlineSettings, writeEffect,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

export struct TurnBindings {
	@binding(0) turnedFrame: Texture2d;
	@binding(0) turnedSampler: Sampler;
}

// Red to green, green to blue, blue to red.
export function turnFs(input: PostInput, b: TurnBindings): Vec4f {
	const size = textureDimensions(b.turnedFrame, 0);
	const at = input.position.xy / vec2f(size.x as float32, size.y as float32);
	const c = textureSampleLevel(b.turnedFrame, b.turnedSampler, at, 0.0);
	return vec4f(c.z, c.x, c.y, c.w);
}

shaderProgram(turnProgram, fullscreenVs, turnFs);

export struct PaintParams {
	paint: Vec4f;
}

export struct PaintBindings {
	@binding(0) paintedFrame: Texture2d;
	@binding(1) @sampleType(unfilterable_float) paintedDepth: Texture2d;
	@binding(0) paintParams: PaintParams;
}

// The paint wherever the scene drew something.
export function paintFs(input: PostInput, b: PaintBindings): Vec4f {
	const at = vec2i(input.position.xy);
	const depth = textureLoad(b.paintedDepth, at, 0).x;
	return depth < 1.0 ? b.paintParams.paint : textureLoad(b.paintedFrame, at, 0);
}

shaderProgram(paintProgram, fullscreenVs, paintFs);

struct Stage {
	effects: Vec<ScreenEffect>;
	fxaa: boolean;
	outline: boolean;
	object: string;
	// The colour beside the object, of a blue outline or of its bloom; "" when neither is looked for.
	edge: string;
}

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const RED: Rgba = { red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0 };
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const OBJECT: Vec3 = { x: -0.7, y: 0.0, z: 0.0 };
const OVERLAY: Vec3 = { x: 0.7, y: 0.0, z: 0.0 };
// Two pixels outside the object, where its outline lies on the black background.
const EDGE: Vec3 = { x: -0.28, y: 0.0, z: 0.0 };
const LIT: int64 = 128;
const OUTLINED: int64 = 64;
const BEFORE: ScreenEffect =
	{ program: turnProgram, step: EffectStep.BeforeToneMap, params: [] };
const AFTER: ScreenEffect =
	{ program: turnProgram, step: EffectStep.AfterToneMap, params: [] };
const PAINT: ScreenEffect =
	{ program: paintProgram, step: EffectStep.AfterToneMap, params: [0.0, 1.0, 1.0, 1.0] };
// One pass, two, three and four over the frame, which ends in the same target each time; the
// overlay's red quad is drawn after them all.
const STAGES: Vec<Stage> = [
	{ effects: [], fxaa: false, outline: false, object: "red", edge: "" },
	{ effects: [AFTER], fxaa: false, outline: false, object: "green", edge: "" },
	{ effects: [BEFORE], fxaa: false, outline: false, object: "green", edge: "" },
	{ effects: [AFTER, BEFORE], fxaa: false, outline: false, object: "blue", edge: "" },
	{ effects: [BEFORE, AFTER], fxaa: true, outline: false, object: "blue", edge: "" },
	{ effects: [BEFORE, BEFORE, AFTER], fxaa: true, outline: false, object: "red", edge: "" },
	{ effects: [AFTER], fxaa: false, outline: true, object: "green", edge: "" },
	{ effects: [BEFORE, AFTER], fxaa: true, outline: true, object: "blue", edge: "" },
	{ effects: [PAINT], fxaa: false, outline: false, object: "cyan", edge: "" },
	{ effects: [AFTER, PAINT], fxaa: true, outline: true, object: "cyan", edge: "" },
	{ effects: [AFTER], fxaa: false, outline: true, object: "green", edge: "blue" },
	{ effects: [AFTER, OUTLINE_EFFECT], fxaa: true, outline: true, object: "green", edge: "blue" },
	{ effects: [OUTLINE_EFFECT, AFTER], fxaa: false, outline: true, object: "green", edge: "red" },
	{ effects: [BEFORE, OUTLINE_EFFECT, AFTER], fxaa: true, outline: true, object: "blue", edge: "red" },
	{ effects: [OUTLINE_EFFECT, AFTER], fxaa: false, outline: false, object: "green", edge: "" },
	{ effects: [], fxaa: false, outline: false, object: "red", edge: "" },
];
const PAINT_LIT: ScreenEffect = { ...PAINT, step: EffectStep.BeforeToneMap };
// Drawn with bloom: what is painted after it leaves the glow of the red below, and what turns the
// colours after it turns the glow too.
const BLOOM_STAGES: Vec<Stage> = [
	{ effects: [PAINT_LIT], fxaa: false, outline: false, object: "cyan", edge: "cyan" },
	{ effects: [PAINT_LIT, BLOOM_EFFECT], fxaa: true, outline: false, object: "cyan", edge: "cyan" },
	{ effects: [BLOOM_EFFECT, PAINT_LIT], fxaa: false, outline: false, object: "cyan", edge: "red" },
	{ effects: [BLOOM_EFFECT, BEFORE], fxaa: false, outline: false, object: "green", edge: "green" },
];
const hdr: boolean = voidCaptureEnvInt("VOID_EFFECTS_HDR", 0) != 0;
const stages: Vec<Stage> = hdr ? [...STAGES, ...BLOOM_STAGES] : STAGES;
// 1 sets no effect, 2 keeps the first paint where the last stages write another.
const control: int32 = voidCaptureEnvInt("VOID_EFFECTS_CONTROL", 0);
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_HDR_UNIFORM_LENGTH + FORWARD_OUTLINE_UNIFORM_LENGTH + 2 * MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
let renderer: ForwardRenderer | null = null;
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let rewritten: boolean = false;

function fail(message: string): void {
	console.log(`FAIL app effects: hdr ${hdr}, stage ${stage}: ${message}`);
	voidCaptureExit(1);
}

function materialIn(phase: Phase): MaterialId {
	const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	const values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!writeUniforms(context, block.value, values).ok) { unreachable; }
	const plain: RenderState = RenderState.defaults().withCulling(Face.None);
	const added = addMaterial(context, {
		...Material.plain(Program.Lit,
			phase == Phase.Opaque ? plain : plain.withDepth(false, Compare.Always), phase),
		uniforms: block.value,
	});
	if (!added.ok) { unreachable; }
	return added.value;
}

function addSquare(middle: Vec3, phase: Phase): void {
	let data: MeshData = MeshData.empty();
	const s: float32 = 0.4;
	if (!addQuad(data, vec3(middle.x - s, -s, 0.0), vec3(middle.x + s, -s, 0.0),
		vec3(middle.x + s, s, 0.0), vec3(middle.x - s, s, 0.0), vec3(0.0, 0.0, 1.0), RED).ok) {
		unreachable;
	}
	const mesh = addMeshData(context, data);
	if (!mesh.ok) { unreachable; }
	if (!addMeshNode(
		scene, scene.rootId(), Transform3D.identity(), mesh.value, materialIn(phase)).ok) {
		unreachable;
	}
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const made = hdr ?
		ForwardRenderer.createHdr(context, BLACK) : ForwardRenderer.create(context, BLACK);
	if (!made.ok) { fail(`create ${made.error.toString()}`); unreachable; }
	renderer = made.value;
	addSquare(OBJECT, Phase.Opaque);
	addSquare(OVERLAY, Phase.Overlay);
	setAmbient(scene, vec3(1.0, 1.0, 1.0));
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 10.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.01, snap: false },
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function colourAt(view: CameraView, point: Vec3, lit: int64 = LIT): string {
	const p: Vec3 = view.project(point, SCREEN, true);
	const rgb: int64 = voidCapturePixel(0, p.x as int32, p.y as int32) >> 8;
	const red: boolean = ((rgb >> 16) & 255) > lit;
	const green: boolean = ((rgb >> 8) & 255) > lit;
	const blue: boolean = (rgb & 255) > lit;
	if (red) { return green || blue ? "mixed" : "red"; }
	if (green) { return blue ? "cyan" : "green"; }
	return blue ? "blue" : "nothing";
}

function frame(): void {
	const forward: ForwardRenderer | null = renderer;
	if (forward === null) { unreachable; }
	const asked: Stage = stages[stage];
	if (!rewritten) {
		setEffects(forward, control == 1 ? [] : asked.effects);
		if (hdr) {
			setBloom(forward, stage < STAGES.length ? null : {
				...BloomSettings.natural(), compositeMode: BloomCompositeMode.Additive, intensity: 0.4,
			});
		}
		setFxaa(forward, asked.fxaa);
		setOutlineBlend(forward, !asked.outline ? 0.0 : asked.edge == "" ? 0.01 : 0.4);
		setOutlineSettings(forward, {
			...ForwardOutlineSettings.defaults(), color: { x: 0.0, y: 0.0, z: 1.0, w: 1.0 }, pixelWidth: 8.0,
		});
	} else if (control != 2) {
		const paint = asked.effects.findIndex((effect) => effect.program == paintProgram);
		writeEffect(forward, paint as int32, [0.0, 0.0, 1.0, 1.0]);
	}
	if (refresh(scene, items) != 2) { fail("the scene lost a mesh"); }
	if (!collectLights(scene, lights).ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`the renderer refused: ${drawn.error.toString()}`); }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	const object: string = colourAt(view, OBJECT);
	const overlay: string = colourAt(view, OVERLAY);
	const wanted: string = rewritten ? "blue" : asked.object;
	if (object != wanted) { fail(`the object is ${object}, not ${wanted}`); }
	if (colourAt(view, vec3(0.0, 0.9, 0.0)) != "nothing") { fail("the background is not left alone"); }
	const edge: string = colourAt(view, EDGE, OUTLINED);
	if (asked.edge != "" && !rewritten && edge != asked.edge) { fail(`the edge is ${edge}, not ${asked.edge}`); }
	if (overlay != "red") { fail(`the overlay is ${overlay}, not red`); }
	console.log(`app effects: hdr ${hdr}, stage ${stage}, object ${object}, overlay ${overlay}`);
	if (asked.object == "cyan" && !rewritten) { rewritten = true; return; }
	rewritten = false;
	stage++;
	if (stage < stages.length) { return; }
	closeForward(forward);
	console.log("PASS app effects: each in its step, over any number of passes, under the overlay");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
