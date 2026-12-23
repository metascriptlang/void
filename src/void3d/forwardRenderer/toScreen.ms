import { FilterMode } from "../../gpu/state";
import { Sampler, SWAPCHAIN_LAYOUT } from "../../gpu/target";
import { MaterialId } from "../draw";
import { drawScaledCopy } from "../screenFx";
import { RendererError, drawScreen, openScreen } from "../renderer";
import { ForwardRenderer, screenTriangle, stopOnClosed } from "./state";

function stopOnScreenDraw(error: RendererError): void {
	if (error == RendererError.ForeignMesh || error == RendererError.ForeignMaterial) {
		console.log("void3d: drawToScreen with a copy material or screen mesh of another context");
		unreachable;
	}
	console.log(
		"void3d: drawToScreen after the preset's copy material, texture or screen mesh changed",
	);
	unreachable;
}

// Into the screen pass the caller has open: its pipelines are keyed on SWAPCHAIN_LAYOUT.
// Copy preserves the final premultiplied RGBA, including an outlined transparent clear.
export function drawToScreen(renderer: ForwardRenderer): void {
	if (renderer.closed) { stopOnClosed("drawToScreen"); }
	copyToScreen(renderer, renderer.copyMaterial);
}

// Heaps' Copy.run with a blend (h3d/pass/Copy.hx), premultiplied over the screen pass.
export function drawOverScreen(renderer: ForwardRenderer): void {
	if (renderer.closed) { stopOnClosed("drawOverScreen"); }
	copyToScreen(renderer, renderer.overMaterial);
}

function copyToScreen(renderer: ForwardRenderer, material: MaterialId): void {
	openScreen(renderer.core);
	const copied: Result<int32, RendererError> =
		drawScreen(renderer.core, material, SWAPCHAIN_LAYOUT);
	if (!copied.ok) { stopOnScreenDraw(copied.error); }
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
