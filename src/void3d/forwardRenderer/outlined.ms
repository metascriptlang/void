import { PixelFormat, LoadAction, endPass } from "../../gpu/door";
import { Compare } from "../../gpu/state";
import { Material, Phase } from "../material";
import { TargetLayout, beginPass } from "../../gpu/target";
import { DrawContext, DrawItem } from "../draw";
import { ApartNormals, ForwardOutlinePass, OUTLINE_SCENE_LAYOUT } from "../forwardOutline";
import { ToneMapPass, linearBackground } from "../toneMap";
import { shows } from "../sky";
import { ListPart } from "../passList";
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
import { ImageViewId, NO_SAMPLER, NO_VIEW } from "../../gpu/handles";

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
	if (outline.linearSampler.handle == NO_SAMPLER) { outline.adoptContext(); }
	const reversedDepth: boolean = core.reversedDepth;
	outline.resize(width, height, renderer.outlineSettings.pixelWidth != 2.0, reversedDepth);
	const toneMap: ToneMapPass | null = renderer.toneMap;
	const hdr: boolean = toneMap !== null;
	const layout: TargetLayout = {
		...(hdr ? FORWARD_HDR_LAYOUT : FORWARD_LAYOUT), reversedDepth: reversedDepth,
	};
	const opaqueLayout: TargetLayout = {
		...OUTLINE_SCENE_LAYOUT, color0: layout.color0, reversedDepth: reversedDepth,
	};
	if (toneMap !== null) {
		outline.sceneColors[0] = toneMap.target.asColor(LoadAction.Clear,
			linearBackground(renderer.background));
		outline.translucentColors[0] = toneMap.target.asColor(LoadAction.Load, SCREEN_CLEAR);
	} else {
		outline.sceneColors[0] = renderer.sceneColors[0];
		outline.translucentColors[0] = renderer.shown.at.asColor(LoadAction.Load, SCREEN_CLEAR);
	}
	outline.splitOpaque(core, items);
	beginPass(outline.sceneColors, outline.sceneDepth, "scene");
	drawPhase(core, Phase.Opaque, items, opaqueLayout, NO_VIEW, outline.together);
	endPass();
	const apart: ListPart = outline.apart;
	if (apart.order.length > 0) {
		beginPass(outline.translucentColors, outline.translucentDepth, "scene without normals");
		drawPhase(core, Phase.Opaque, items, layout, NO_VIEW, apart);
		endPass();
		beginPass(outline.normalColors, outline.translucentDepth, "normals");
		const normals: ApartNormals = outline.apartNormals;
		normals.draw(core, items, apart);
		endPass();
	}
	if (core.phaseCount(Phase.Alpha) + core.phaseCount(Phase.Additive) > 0 ||
		renderer.sky.shows()) {
		const depthView: ImageViewId = core.softParticles
			? copySoftDepth(renderer, outline.depth)
			: NO_VIEW;
		beginPass(outline.translucentColors, outline.translucentDepth, "blended");
		drawSkyPass(renderer, layout);
		if (looksThrough(core, items)) {
			endPass();
			takeBehind(renderer, toneMap === null ? renderer.shown.at : toneMap.target);
			beginPass(outline.translucentColors, outline.translucentDepth, "blended");
		}
		drawPhase(core, Phase.Alpha, items, layout, depthView);
		drawPhase(core, Phase.Additive, items, layout, depthView);
		endPass();
	}
	drawTail(renderer, items, outline.translucentDepth, outline.depth.asTexture(), outline);
}
