import { Vec4 } from "../../math/math3d";
import { StoreAction, endPass } from "../../gpu/door";
import { Phase } from "../material";
import { TargetLayout, beginPass, NO_DEPTH } from "../../gpu/target";
import { DrawItem } from "../draw";
import { ToneMapPass } from "../toneMap";
import { Renderer, drawPhase } from "../renderer";
import { copyToScreen, finishScreenPass } from "../screenPass";
import { PixelArtRenderer, POST_LAYOUT, sceneLayout, stopOnClosed } from "./state";
import { postReadsDepth } from "./settings";

export const SCREEN_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

function storeWhen(read: boolean): StoreAction {
	return read ? StoreAction.Store : StoreAction.DontCare;
}

export function drawScene(renderer: PixelArtRenderer, items: Readonly<Span<DrawItem>>): void {
	const core: Renderer = renderer.core;
	const translucent: boolean =
		core.phaseCount(Phase.Alpha) + core.phaseCount(Phase.Additive) > 0;
	const sampled: boolean = renderer.settings.postReadsDepth();
	renderer.sceneDepth.store = storeWhen(translucent || sampled);
	renderer.translucentDepth.store = storeWhen(sampled);
	const scene: TargetLayout = renderer.sceneLayout(false);
	const blended: TargetLayout = renderer.sceneLayout(true);
	beginPass(renderer.sceneColors, renderer.sceneDepth, "scene");
	drawPhase(core, Phase.Opaque, items, scene);
	endPass();
	if (!translucent) { return; }
	beginPass(renderer.translucentColors, renderer.translucentDepth, "blended");
	drawPhase(core, Phase.Alpha, items, blended);
	drawPhase(core, Phase.Additive, items, blended);
	endPass();
}

// prepareFrame refused the frame before any pass if either screen material, its texture, its block
// or the screen mesh were gone.
export function drawPost(renderer: PixelArtRenderer): void {
	beginPass(renderer.postColors, NO_DEPTH, "pixel-art post");
	finishScreenPass(renderer.core, renderer.postMaterial, POST_LAYOUT);
}

// prepareFrame refused the frame before any pass if the tone map material was gone; Stage.ToneMap
// is planned only for a preset with one.
export function drawToneMap(renderer: PixelArtRenderer): void {
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap === null) { unreachable; }
	toneMap.drawBloom(renderer.core, toneMap.target);
	toneMap.draw(renderer.core, toneMap.target, renderer.toneMapColors);
}

export function drawToScreen(renderer: PixelArtRenderer): void {
	if (renderer.closed) { stopOnClosed("drawToScreen"); }
	copyToScreen(renderer.core, renderer.blitMaterial, "blit");
}

export function drawOverScreen(renderer: PixelArtRenderer): void {
	if (renderer.closed) { stopOnClosed("drawOverScreen"); }
	copyToScreen(renderer.core, renderer.overMaterial, "blit");
}
