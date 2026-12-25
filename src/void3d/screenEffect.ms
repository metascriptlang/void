// An app's own pass over a whole frame, h3d.impl.RendererFX. Its program is the app's:
//
//     export struct TintBindings {
//         @binding(0) frame: Texture2d;
//         @binding(0) frameSampler: Sampler;
//         @binding(0) tint: TintParams;
//     }
//     export function tintFs(input: PostInput, b: TintBindings): Vec4f { … }
//     shaderProgram(tintProgram, fullscreenVs, tintFs);
//
// Texture 0 is the frame so far, of the size of what is drawn, premultiplied by its alpha; sampler 0
// is linear and clamps. A program that declares texture 1 reads the scene's depth there, with
// textureLoad and @sampleType(unfilterable_float). Block 0 holds the effect's `params`.

import { Vec4 } from "../math/math3d";
import {
	LoadAction, endPass, programCount, programLayout, samplerSlotMask, storageSlotMask, textureSlotMask,
	uniformBlockBytes, uniformSlotMask,
} from "../gpu/door";
import {
	BINDING_LENGTH, BINDING_SAMPLER, BINDING_VERTEX_BUFFER, BINDING_VIEW, applyBindings, applyPipeline,
	applyUniforms, draw,
} from "../gpu/draw";
import { devicePipelines, pipelineFor } from "../gpu/pipeline";
import { ColorAttachment, NO_DEPTH, RenderTarget, beginPass, layoutOf } from "../gpu/target";
import { screenState } from "./screenFx";
import { BufferId, ImageViewId, SamplerId } from "../gpu/handles";

export enum EffectStep {
	// Over the lit colour: linear and unclamped in an HDR preset, encoded in one made by `create`.
	BeforeToneMap,
	// Over the encoded colour, under the Overlay phase and FXAA.
	AfterToneMap,
}

export struct ScreenEffect {
	program: int32;
	step: EffectStep;
	params: Vec<float32>;
}

// The renderer's own full-frame passes among an app's effects, in the list's order as Heaps' effects
// are, and drawn only while setOutlineBlend or setBloom asks for them. Without a place in the list the
// line drawing comes last, over the Overlay phase too (docs/forwardOutline.md), and the bloom after
// every effect of its step.
// PENDING3D: bloom-mixes-where-it-stands
const OUTLINE_PROGRAM: int32 = -2;
const BLOOM_PROGRAM: int32 = -3;
export const OUTLINE_EFFECT: ScreenEffect =
	{ program: OUTLINE_PROGRAM, step: EffectStep.AfterToneMap, params: [] };
export const BLOOM_EFFECT: ScreenEffect =
	{ program: BLOOM_PROGRAM, step: EffectStep.BeforeToneMap, params: [] };

@inline export function isOutline(this effect: Readonly<ScreenEffect>): boolean {
	return effect.program == OUTLINE_PROGRAM;
}

@inline export function isBloom(this effect: Readonly<ScreenEffect>): boolean {
	return effect.program == BLOOM_PROGRAM;
}

@inline export function isOwnPass(this effect: Readonly<ScreenEffect>): boolean {
	return effect.isOutline() || effect.isBloom();
}

const DEPTH_VIEW: uint32 = 2;
const NO_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

export function readsDepth(program: int32): boolean {
	return (textureSlotMask(program) & DEPTH_VIEW) != 0;
}

// What keeps the program from being drawn as an effect, or null.
export function effectRefusal(program: int32, params: int32): string | null {
	if (program < 0 || program >= programCount()) { return "is no registered program"; }
	if ((textureSlotMask(program) & 1) == 0) { return "does not read the frame at texture 0"; }
	if (textureSlotMask(program) > 3) { return "declares a texture past slot 1"; }
	if (samplerSlotMask(program) > 1) { return "declares a sampler past slot 0"; }
	if (uniformSlotMask(program) > 1) { return "declares a uniform block past slot 0"; }
	if (storageSlotMask(program) != 0) { return "declares a storage buffer"; }
	const floats: int32 = uniformBlockBytes(program, 0) / 4;
	return floats == params ? null : `takes ${floats} floats and is given ${params}`;
}

// The colour the full-screen passes of a frame hand on: each reads `at` and draws over `other`.
export interface FrameColours {
	at: RenderTarget;
	other: RenderTarget;
	colors: Vec<ColorAttachment>;
	// Scratch of drawEffect, BINDING_LENGTH words.
	bindings: Vec<uint32>;
}

export function coloursBetween(at: RenderTarget, other: RenderTarget): FrameColours {
	return { at: at, other: other, colors: new Array(1), bindings: new Array(BINDING_LENGTH) };
}

// The attachment that replaces what the frame holds, for a pass that covers it; `handOn` after it.
export function nextColors(this frame: FrameColours): Vec<ColorAttachment> {
	frame.colors[0] = frame.other.asColor(LoadAction.DontCare, NO_CLEAR);
	return frame.colors;
}

export function handOn(this frame: FrameColours): void {
	const drawn: RenderTarget = frame.other;
	frame.other = frame.at;
	frame.at = drawn;
}

// The attachment that draws over what the frame holds so far.
export function keptColors(this frame: FrameColours): Vec<ColorAttachment> {
	frame.colors[0] = frame.at.asColor(LoadAction.Load, NO_CLEAR);
	return frame.colors;
}

export function drawEffect(
	program: int32, params: Readonly<Span<float32>>, frame: FrameColours, triangle: BufferId,
	sampler: SamplerId, depthView: ImageViewId, name: string,
): void {
	beginPass(frame.nextColors(), NO_DEPTH, name);
	applyPipeline(pipelineFor(devicePipelines(), program, programLayout(program), false,
		screenState(), layoutOf(frame.colors, NO_DEPTH)));
	frame.bindings[BINDING_VERTEX_BUFFER] = triangle;
	frame.bindings[BINDING_VIEW] = frame.at.asTexture();
	frame.bindings[BINDING_VIEW + 1] = readsDepth(program) ? depthView : 0;
	frame.bindings[BINDING_SAMPLER] = samplerSlotMask(program) != 0 ? sampler : 0;
	applyBindings(frame.bindings);
	if (params.length > 0) { applyUniforms(0, params); }
	draw(0, 3, 1);
	endPass();
	frame.handOn();
}
