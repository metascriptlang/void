import { SceneDepth, noSceneDepth } from "../../particles/sceneDepth";
import { PassState, passState, screenHasDepth, viewAlive } from "../../gpu/door";
import { FilterMode } from "../../gpu/state";
import { Sampler, SWAPCHAIN_LAYOUT } from "../../gpu/target";
import { stop } from "../stop";
import { drawScaledCopy } from "../screenFx";
import { openScreen } from "../renderer";
import { copyToScreen } from "../screenPass";
import { drawSceneDepthCopy } from "../shadowCopy";
import { ForwardRenderer, screenTriangle, stopOnClosed } from "./state";
import { NO_VIEW } from "../../gpu/handles";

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

// The last prepared frame's depth and camera, for a particle system that collides with what was
// drawn (ParticleSystem.sceneDepth); it holds no depth until the frame after the first call. A
// frame stores its depth from then on, which a tiled GPU otherwise skips.
export function depthSeen(this renderer: ForwardRenderer): SceneDepth {
	renderer.keepsSeen = true;
	return viewAlive(renderer.seen.view) ? renderer.seen : noSceneDepth();
}

// The depth of the frame last prepared into the open screen pass of `screenWidth` x `screenHeight`
// pixels, so that what is drawn there after it is cut by the scene: a 2D node at FollowedPlace.depth, as
// Heaps' h2d tests the depth buffer h3d filled. False where there is none to cut by: until the frame
// after the first call (depthSeen), and on a screen with no depth buffer, which setScreenDepth asks for.
export function drawDepthToScreen(
	renderer: ForwardRenderer, screenWidth: int32, screenHeight: int32,
): boolean {
	if (renderer.closed) { stopOnClosed("drawDepthToScreen"); }
	if (passState() != PassState.Screen) {
		stop("drawDepthToScreen outside a screen pass; open one with beginScreenPass");
	}
	const seen: SceneDepth = renderer.depthSeen();
	if (seen.view == NO_VIEW || !screenHasDepth()) { return false; }
	drawSceneDepthCopy(renderer.softDepthCopy, seen.view, SWAPCHAIN_LAYOUT,
		(seen.camera.width as float32) / (screenWidth as float32),
		(seen.camera.height as float32) / (screenHeight as float32), seen.camera.reversed);
	return true;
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
