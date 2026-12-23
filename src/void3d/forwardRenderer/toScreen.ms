import { FilterMode } from "../../gpu/state";
import { Sampler, SWAPCHAIN_LAYOUT } from "../../gpu/target";
import { drawScaledCopy } from "../screenFx";
import { openScreen } from "../renderer";
import { copyToScreen } from "../screenPass";
import { ForwardRenderer, screenTriangle, stopOnClosed } from "./state";

// Copy preserves the final premultiplied RGBA, including an outlined transparent clear.
export function drawToScreen(renderer: ForwardRenderer): void {
	if (renderer.closed) { stopOnClosed("drawToScreen"); }
	copyToScreen(renderer.core, renderer.copyMaterial, "copy");
}

// Heaps' Copy.run with a blend (h3d/pass/Copy.hx), premultiplied over the screen pass.
export function drawOverScreen(renderer: ForwardRenderer): void {
	if (renderer.closed) { stopOnClosed("drawOverScreen"); }
	copyToScreen(renderer.core, renderer.overMaterial, "copy");
}

// drawToScreen and drawOverScreen stretching the target over a screen pass of `screenWidth` x
// `screenHeight` pixels, so a frame prepared at a fraction of the screen's size fills it; `filter`
// is how the target is read between its texels.
export function drawToScreenScaled(
	renderer: ForwardRenderer,
	screenWidth: int32,
	screenHeight: int32,
	filter: FilterMode,
): void {
	if (renderer.closed) { stopOnClosed("drawToScreenScaled"); }
	scaledToScreen(renderer, screenWidth, screenHeight, filter, false);
}

export function drawOverScreenScaled(
	renderer: ForwardRenderer,
	screenWidth: int32,
	screenHeight: int32,
	filter: FilterMode,
): void {
	if (renderer.closed) { stopOnClosed("drawOverScreenScaled"); }
	scaledToScreen(renderer, screenWidth, screenHeight, filter, true);
}

function scaledToScreen(
	renderer: ForwardRenderer,
	screenWidth: int32,
	screenHeight: int32,
	filter: FilterMode,
	over: boolean,
): void {
	openScreen(renderer.core);
	const sampler: Sampler =
		filter == FilterMode.Linear ? renderer.linearSampler : renderer.sampler;
	drawScaledCopy(renderer.scaledCopy, renderer.colorTarget.asTexture(), sampler.asHandle(),
		screenTriangle(renderer), screenWidth, screenHeight, over, SWAPCHAIN_LAYOUT);
}
