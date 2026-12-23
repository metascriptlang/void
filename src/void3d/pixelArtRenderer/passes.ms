import { Vec4 } from "../../math/math3d";
import { StoreAction, endPass } from "../../gpu/door";
import { Phase } from "../material";
import { TargetLayout, NO_DEPTH, SWAPCHAIN_LAYOUT, beginPass } from "../../gpu/target";
import { DrawItem, MaterialId } from "../draw";
import { ToneMapPass } from "../toneMap";
import { Renderer, RendererError, drawPhase, drawScreen, openScreen } from "../renderer";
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
	beginPass(renderer.sceneColors, renderer.sceneDepth);
	drawPhase(core, Phase.Opaque, items, scene);
	endPass();
	if (!translucent) { return; }
	beginPass(renderer.translucentColors, renderer.translucentDepth);
	drawPhase(core, Phase.Alpha, items, blended);
	drawPhase(core, Phase.Additive, items, blended);
	endPass();
}

// prepareFrame refused the frame before any pass if either screen material, its texture, its block
// or the screen mesh were gone.
export function drawPost(renderer: PixelArtRenderer): void {
	beginPass(renderer.postColors, NO_DEPTH);
	const drawn: Result<int32, RendererError> =
		drawScreen(renderer.core, renderer.postMaterial, POST_LAYOUT);
	if (!drawn.ok) { unreachable; }
	endPass();
}

// prepareFrame refused the frame before any pass if the tone map material was gone; Stage.ToneMap
// is planned only for a preset with one.
export function drawToneMap(renderer: PixelArtRenderer): void {
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) {
		toneMap.draw(renderer.core, renderer.toneMapColors);
		return;
	}
	unreachable;
}

function drawBlit(renderer: PixelArtRenderer, material: MaterialId): void {
	const drawn: Result<int32, RendererError> =
		drawScreen(renderer.core, material, SWAPCHAIN_LAYOUT);
	if (!drawn.ok) { stopOnScreenDraw(drawn.error); }
}

function stopOnScreenDraw(error: RendererError): void {
	if (error == RendererError.ForeignMesh || error == RendererError.ForeignMaterial) {
		console.log("void3d: drawToScreen with a blit material or screen mesh of another context");
		unreachable;
	}
	console.log(
		"void3d: drawToScreen after the preset's blit material, texture or screen mesh changed",
	);
	unreachable;
}

// Into the screen pass the caller has open: its pipelines are keyed on SWAPCHAIN_LAYOUT.
export function drawToScreen(renderer: PixelArtRenderer): void {
	if (renderer.closed) { stopOnClosed("drawToScreen"); }
	openScreen(renderer.core);
	drawBlit(renderer, renderer.blitMaterial);
}

export function drawOverScreen(renderer: PixelArtRenderer): void {
	if (renderer.closed) { stopOnClosed("drawOverScreen"); }
	openScreen(renderer.core);
	drawBlit(renderer, renderer.overMaterial);
}
