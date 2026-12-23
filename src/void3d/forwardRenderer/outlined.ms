import { PixelFormat, LoadAction, endPass, depthZeroToOne } from "../../gpu/door";
import { Compare } from "../../gpu/state";
import { Material, Phase } from "../material";
import { RenderTarget, TargetLayout, beginPass } from "../../gpu/target";
import { DrawContext, DrawItem } from "../draw";
import { ForwardOutlinePass, OUTLINE_SCENE_LAYOUT } from "../forwardOutline";
import { ToneMapPass, linearBackground } from "../toneMap";
import { shows } from "../sky";
import { Renderer, drawPhase } from "../renderer";
import {
	ForwardRenderer,
	ForwardError,
	FORWARD_LAYOUT,
	FORWARD_HDR_LAYOUT,
	SCREEN_CLEAR,
} from "./state";
import { copySoftDepth, looksThrough, takeBehind, drawSkyPass } from "./scenePasses";
import { drawTail } from "./tail";

export function outlinePhases(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
): ForwardError | null {
	for (const item of items) {
		if (!context.hasMaterial(item.material)) { continue; }
		const material: Borrow<Material> = context.materials[item.material.index];
		if (material.phase == Phase.Opaque) {
			if (material.pass.blends()) { return ForwardError.OutlineBlendedOpaque; }
			if (!material.pass.depthWrite ||
				(material.pass.depthTest != Compare.Less &&
					material.pass.depthTest != Compare.LessEqual)) {
				return ForwardError.OutlineOpaqueDepth;
			}
		} else if (material.pass.depthWrite) {
			return ForwardError.OutlineTranslucentDepthWrite;
		}
	}
	return null;
}

export function drawOutlined(
	renderer: ForwardRenderer,
	outline: ForwardOutlinePass,
	items: Readonly<Span<DrawItem>>,
	width: int32,
	height: int32,
): void {
	const core: Renderer = renderer.core;
	if (outline.linearSampler.handle == 0) { outline.adoptContext(); }
	outline.resize(width, height, renderer.outlineSettings.pixelWidth != 2.0);
	const toneMap: ToneMapPass | null = renderer.toneMap;
	const hdr: boolean = toneMap !== null;
	const opaqueLayout: TargetLayout = hdr ?
		{ ...OUTLINE_SCENE_LAYOUT, color0: PixelFormat.Rgba16f } : OUTLINE_SCENE_LAYOUT;
	if (toneMap !== null) {
		outline.sceneColors[0] = toneMap.target.asColor(LoadAction.Clear,
			linearBackground(renderer.background));
		outline.translucentColors[0] = toneMap.target.asColor(LoadAction.Load, SCREEN_CLEAR);
	} else {
		outline.sceneColors[0].clear = renderer.sceneColors[0].clear;
	}
	beginPass(outline.sceneColors, outline.sceneDepth);
	drawPhase(core, Phase.Opaque, items, opaqueLayout);
	endPass();
	if (core.phaseCount(Phase.Alpha) + core.phaseCount(Phase.Additive) > 0 ||
		renderer.sky.shows()) {
		const depthView: uint32 = core.softParticles ? copySoftDepth(renderer, outline.depth) : 0;
		beginPass(outline.translucentColors, outline.translucentDepth);
		const layout: TargetLayout = hdr ? FORWARD_HDR_LAYOUT : FORWARD_LAYOUT;
		drawSkyPass(renderer, layout);
		if (looksThrough(core, items)) {
			endPass();
			takeBehind(renderer, toneMap === null ? outline.lit : toneMap.target);
			beginPass(outline.translucentColors, outline.translucentDepth);
		}
		drawPhase(core, Phase.Alpha, items, layout, depthView);
		drawPhase(core, Phase.Additive, items, layout, depthView);
		endPass();
	}
	const mixed: RenderTarget = renderer.shown.at;
	renderer.shown.at = outline.lit;
	drawTail(renderer, items, outline.translucentDepth, outline.depth.asTexture());
	outline.prepare(core.context, renderer.outlineSettings, renderer.outlineBlend,
		depthZeroToOne(), renderer.sampler.asHandle(), renderer.shown.at.asTexture());
	renderer.shown.at = mixed;
	outline.drawMask(core);
	if (renderer.outlineSettings.pixelWidth != 2.0) { outline.drawWidth(core); }
	outline.drawMix(core, renderer.sceneColors);
}
