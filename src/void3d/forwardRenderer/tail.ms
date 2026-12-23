import { PixelFormat, endPass } from "../../gpu/door";
import { Phase } from "../material";
import {
	ColorAttachment,
	DepthAttachment,
	TargetLayout,
	NO_DEPTH,
	beginPass,
} from "../../gpu/target";
import { DrawItem } from "../draw";
import { ToneMapPass } from "../toneMap";
import { Renderer, drawPhase, drawDecals, sceneDepthFormat } from "../renderer";
import { ForwardRenderer, FORWARD_LAYOUT, FORWARD_HDR_LAYOUT } from "./state";

// The decal pass's: the scene's colour, kept, and no depth, which the decals read as a texture.
const FORWARD_DECAL_LAYOUT: TargetLayout = { ...FORWARD_LAYOUT, depth: PixelFormat.None };
const FORWARD_HDR_DECAL_LAYOUT: TargetLayout = { ...FORWARD_HDR_LAYOUT, depth: PixelFormat.None };

// The decal pass of `phase` over the colour `colors` keeps, reading the scene's depth at
// `depthView`: the lit colour for Decal, the tone-mapped one for DecalAfterToneMap.
function drawSceneDecals(
	renderer: ForwardRenderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	colors: Readonly<Span<ColorAttachment>>,
	depthView: uint32,
): void {
	const core: Renderer = renderer.core;
	if (core.phaseCount(phase) == 0) { return; }
	const layout: TargetLayout = phase == Phase.Decal && core.linearOutput ?
		FORWARD_HDR_DECAL_LAYOUT : FORWARD_DECAL_LAYOUT;
	beginPass(colors, NO_DEPTH);
	drawDecals(core, phase, items, layout, depthView, renderer.sampler.asHandle());
	endPass();
}

// The steps after the scene lists, in pbr.Renderer's order (Renderer.hx:702-717): the decals and
// the items of BeforeToneMap over the lit colour, the tone map when the scene was drawn into an
// HDR target, then the decals, the items of AfterToneMap and the Overlay over the tone-mapped
// colour, which a preset with no tone map pass leaves in the scene colour itself.
export enum TailStage {
	Decal,
	BeforeToneMap,
	ToneMap,
	DecalAfterToneMap,
	AfterToneMap,
	Overlay,
}

const HDR_TAIL: Vec<TailStage> = [
	TailStage.Decal, TailStage.BeforeToneMap, TailStage.ToneMap, TailStage.DecalAfterToneMap,
	TailStage.AfterToneMap, TailStage.Overlay,
];
const LDR_TAIL: Vec<TailStage> = [
	TailStage.Decal, TailStage.BeforeToneMap, TailStage.DecalAfterToneMap,
	TailStage.AfterToneMap, TailStage.Overlay,
];

export function tailStageCount(hdr: boolean): int32 {
	return (hdr ? HDR_TAIL.length : LDR_TAIL.length) as int32;
}

export function tailStageAt(hdr: boolean, at: int32): TailStage {
	return hdr ? HDR_TAIL[at] : LDR_TAIL[at];
}

// Each stage into the colour it belongs to: `before` the lit one, `toneMapped` what the tone map
// writes, `after` the tone-mapped one; `depth` is the scene depth the scene pass stored, loaded for
// the items that test it, and `depthView` the same depth sampled by the decals.
export function drawTail(
	renderer: ForwardRenderer,
	items: Readonly<Span<DrawItem>>,
	before: Readonly<Span<ColorAttachment>>,
	toneMapped: Readonly<Span<ColorAttachment>>,
	after: Readonly<Span<ColorAttachment>>,
	depth: DepthAttachment,
	depthView: uint32,
): void {
	const toneMap: ToneMapPass | null = renderer.toneMap;
	const hdr: boolean = toneMap !== null;
	for (let at = 0; at < tailStageCount(hdr); at++) {
		match (tailStageAt(hdr, at)) {
			TailStage.Decal => drawSceneDecals(renderer, Phase.Decal, items, before, depthView),
			TailStage.BeforeToneMap =>
				drawToneMapPhase(renderer, Phase.BeforeToneMap, items, before, depth),
			TailStage.ToneMap => {
				if (toneMap === null) { unreachable; }
				toneMap.draw(renderer.core, toneMapped);
			},
			TailStage.DecalAfterToneMap =>
				drawSceneDecals(renderer, Phase.DecalAfterToneMap, items, after, depthView),
			TailStage.AfterToneMap =>
				drawToneMapPhase(renderer, Phase.AfterToneMap, items, after, depth),
			TailStage.Overlay => drawToneMapPhase(renderer, Phase.Overlay, items, after, depth),
		};
	}
}

// The list of `phase` (BeforeToneMap, AfterToneMap or Overlay) over the colour `colors` keeps,
// with `depth`, the scene depth the scene pass stored, attached and loaded.
function drawToneMapPhase(
	renderer: ForwardRenderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	colors: Readonly<Span<ColorAttachment>>,
	depth: DepthAttachment,
): void {
	const core: Renderer = renderer.core;
	if (core.phaseCount(phase) == 0) { return; }
	const linear: boolean = phase == Phase.BeforeToneMap && core.linearOutput;
	const layout: TargetLayout = {
		...(linear ? FORWARD_HDR_LAYOUT : FORWARD_LAYOUT),
		depth: sceneDepthFormat(core.depthStencil),
	};
	beginPass(colors, depth);
	drawPhase(core, phase, items, layout);
	endPass();
}
