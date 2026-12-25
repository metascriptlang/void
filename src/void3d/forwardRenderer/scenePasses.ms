import { PixelFormat, LoadAction, StoreAction, endPass } from "../../gpu/door";
import { Phase } from "../material";
import { RenderTarget, ColorAttachment, TargetLayout, beginPass } from "../../gpu/target";
import { DrawItem } from "../draw";
import { drawSky } from "../sky";
import { Environment } from "../environment";
import { Renderer, drawPhase } from "../renderer";
import { sceneCopier } from "../sceneCopyHook";
import { TextureId } from "../texture";
import { drawSceneDepthCopy } from "../shadowCopy";
import { keptColors } from "../screenEffect";
import {
	ForwardRenderer, FORWARD_LAYOUT, FAR_DEPTH, litColours, sceneLayout, screenTriangle,
} from "./state";
import { ImageViewId, NO_VIEW } from "../../gpu/handles";

const NO_COLORS: Vec<ColorAttachment> = [];
const SOFT_DEPTH_LAYOUT: TargetLayout = { ...FORWARD_LAYOUT, color0: PixelFormat.None };

// The core's three lists, with the sky after the opaque one, so only what nothing opaque covered
// shows it and translucent items blend over it. One pass, or two in a frame with soft particles or
// with a translucent item that looks through to what is behind it. Soft particles read the depth
// the first one left, copied between them after the sky as URP's DepthCopySchedule.AfterSkybox does
// (UniversalRendererRenderGraph.cs:1281), because WebGL2 refuses to sample the depth a pass
// attaches; `behind` is the colour the first one drew, which is copied there too (sceneCopy.ms).
export function drawSceneLists(
	renderer: ForwardRenderer,
	items: Readonly<Span<DrawItem>>,
	colors: Readonly<Span<ColorAttachment>>,
	behind: RenderTarget | null,
): void {
	const core: Renderer = renderer.core;
	const layout: TargetLayout = renderer.sceneLayout();
	beginPass(colors, renderer.sceneDepth, "scene");
	drawPhase(core, Phase.Opaque, items, layout);
	drawSkyPass(renderer, layout);
	let depthView: ImageViewId = NO_VIEW;
	if (core.softParticles || behind !== null) {
		endPass();
		if (core.softParticles) { depthView = copySoftDepth(renderer, renderer.depthTarget); }
		if (behind !== null) { takeBehind(renderer, behind); }
		beginPass(renderer.litColours().keptColors(), renderer.blendedDepth, "blended");
	}
	drawPhase(core, Phase.Alpha, items, layout, depthView);
	drawPhase(core, Phase.Additive, items, layout, depthView);
	endPass();
}

export function copySoftDepth(renderer: ForwardRenderer, depth: RenderTarget): ImageViewId {
	renderer.softDepth.resize(depth.width, depth.height);
	beginPass(NO_COLORS,
		renderer.softDepth.asDepth(LoadAction.DontCare, FAR_DEPTH, StoreAction.Store), "depth copy");
	drawSceneDepthCopy(renderer.softDepthCopy, depth.asTexture(), SOFT_DEPTH_LAYOUT);
	endPass();
	return renderer.softDepth.asTexture();
}

export function looksThrough(core: Renderer, items: Readonly<Span<DrawItem>>): boolean {
	const copier = sceneCopier();
	const copied: TextureId | null = copier === null ? null : copier.texture(core.context);
	return copied !== null && core.phaseReads(Phase.Alpha, items, copied);
}

export function takeBehind(renderer: ForwardRenderer, scene: RenderTarget): void {
	const copier = sceneCopier();
	if (copier !== null) { copier.take(renderer.core.context, scene, screenTriangle(renderer)); }
}

export function drawSkyPass(renderer: ForwardRenderer, layout: TargetLayout): void {
	const environment: Environment | null = renderer.core.environment;
	if (!renderer.sky.shows() || environment === null) { return; }
	drawSky(renderer.sky, environment, screenTriangle(renderer), layout);
}
