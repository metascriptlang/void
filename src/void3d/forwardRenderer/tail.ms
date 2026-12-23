import { LoadAction, PixelFormat, endPass } from "../../gpu/door";
import { Phase } from "../material";
import {
	DepthAttachment,
	TargetLayout,
	NO_DEPTH,
	beginPass,
} from "../../gpu/target";
import { DrawItem } from "../draw";
import { ToneMapPass } from "../toneMap";
import { Renderer, drawPhase, drawDecals, sceneDepthFormat } from "../renderer";
import { EffectStep, FrameColours, drawEffect, keptColors } from "../screenEffect";
import {
	ForwardRenderer, FORWARD_LAYOUT, FORWARD_HDR_LAYOUT, SCREEN_CLEAR, litColours, screenTriangle,
} from "./state";

// The decal pass's: the scene's colour, kept, and no depth, which the decals read as a texture.
const FORWARD_DECAL_LAYOUT: TargetLayout = { ...FORWARD_LAYOUT, depth: PixelFormat.None };
const FORWARD_HDR_DECAL_LAYOUT: TargetLayout = { ...FORWARD_HDR_LAYOUT, depth: PixelFormat.None };

// The decal pass of `phase` over the colour `frame` holds, reading the scene's depth at
// `depthView`: the lit colour for Decal, the tone-mapped one for DecalAfterToneMap.
function drawSceneDecals(
	renderer: ForwardRenderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	frame: FrameColours,
	depthView: uint32,
): void {
	const core: Renderer = renderer.core;
	if (core.phaseCount(phase) == 0) { return; }
	const layout: TargetLayout = phase == Phase.Decal && core.linearOutput ?
		FORWARD_HDR_DECAL_LAYOUT : FORWARD_DECAL_LAYOUT;
	beginPass(frame.keptColors(), NO_DEPTH);
	drawDecals(core, phase, items, layout, depthView, renderer.sampler.asHandle());
	endPass();
}

// The steps after the scene lists, in pbr.Renderer's order (Renderer.hx:702-717): the decals and
// the items of BeforeToneMap over the lit colour, the tone map when the scene was drawn into an
// HDR target, then the decals, the items of AfterToneMap and the Overlay over the tone-mapped
// colour, which a preset with no tone map pass leaves in the scene colour itself. The app's effects
// follow the items of their step, where its renderer ends the step for them.
export enum TailStage {
	Decal,
	BeforeToneMap,
	EffectsBeforeToneMap,
	ToneMap,
	DecalAfterToneMap,
	AfterToneMap,
	EffectsAfterToneMap,
	Overlay,
}

const HDR_TAIL: Vec<TailStage> = [
	TailStage.Decal, TailStage.BeforeToneMap, TailStage.EffectsBeforeToneMap, TailStage.ToneMap,
	TailStage.DecalAfterToneMap, TailStage.AfterToneMap, TailStage.EffectsAfterToneMap,
	TailStage.Overlay,
];
const LDR_TAIL: Vec<TailStage> = [
	TailStage.Decal, TailStage.BeforeToneMap, TailStage.EffectsBeforeToneMap,
	TailStage.DecalAfterToneMap, TailStage.AfterToneMap, TailStage.EffectsAfterToneMap,
	TailStage.Overlay,
];

export function tailStageCount(hdr: boolean): int32 {
	return (hdr ? HDR_TAIL.length : LDR_TAIL.length) as int32;
}

export function tailStageAt(hdr: boolean, at: int32): TailStage {
	return hdr ? HDR_TAIL[at] : LDR_TAIL[at];
}

// Each stage into the colour it belongs to: litColours before the tone map, `shown` from it on.
// `depth` is the scene depth the scene pass stored, loaded for the items that test it, and
// `depthView` the same depth sampled by the decals and the effects.
export function drawTail(
	renderer: ForwardRenderer,
	items: Readonly<Span<DrawItem>>,
	depth: DepthAttachment,
	depthView: uint32,
): void {
	const toneMap: ToneMapPass | null = renderer.toneMap;
	const hdr: boolean = toneMap !== null;
	const lit: FrameColours = renderer.litColours();
	const shown: FrameColours = renderer.shown;
	for (let at = 0; at < tailStageCount(hdr); at++) {
		match (tailStageAt(hdr, at)) {
			TailStage.Decal => drawSceneDecals(renderer, Phase.Decal, items, lit, depthView),
			TailStage.BeforeToneMap =>
				drawToneMapPhase(renderer, Phase.BeforeToneMap, items, lit, depth),
			TailStage.EffectsBeforeToneMap =>
				drawEffects(renderer, EffectStep.BeforeToneMap, lit, depthView),
			TailStage.ToneMap => {
				if (toneMap === null) { unreachable; }
				shown.colors[0] = shown.at.asColor(LoadAction.DontCare, SCREEN_CLEAR);
				toneMap.draw(renderer.core, lit.at, shown.colors);
			},
			TailStage.DecalAfterToneMap =>
				drawSceneDecals(renderer, Phase.DecalAfterToneMap, items, shown, depthView),
			TailStage.AfterToneMap =>
				drawToneMapPhase(renderer, Phase.AfterToneMap, items, shown, depth),
			TailStage.EffectsAfterToneMap =>
				drawEffects(renderer, EffectStep.AfterToneMap, shown, depthView),
			TailStage.Overlay => drawToneMapPhase(renderer, Phase.Overlay, items, shown, depth),
		};
	}
}

function drawEffects(
	renderer: ForwardRenderer, step: EffectStep, frame: FrameColours, depthView: uint32,
): void {
	for (let i = 0; i < renderer.effects.length; i++) {
		if (renderer.effects[i].step != step) { continue; }
		drawEffect(renderer.effects[i].program, renderer.effects[i].params, frame,
			screenTriangle(renderer), renderer.linearSampler.asHandle(), depthView);
	}
}

// The list of `phase` (BeforeToneMap, AfterToneMap or Overlay) over the colour `frame` holds,
// with `depth`, the scene depth the scene pass stored, attached and loaded.
function drawToneMapPhase(
	renderer: ForwardRenderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	frame: FrameColours,
	depth: DepthAttachment,
): void {
	const core: Renderer = renderer.core;
	if (core.phaseCount(phase) == 0) { return; }
	const linear: boolean = phase == Phase.BeforeToneMap && core.linearOutput;
	const layout: TargetLayout = {
		...(linear ? FORWARD_HDR_LAYOUT : FORWARD_LAYOUT),
		depth: sceneDepthFormat(core.depthStencil),
	};
	beginPass(frame.keptColors(), depth);
	drawPhase(core, phase, items, layout);
	endPass();
}
