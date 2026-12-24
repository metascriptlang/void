// Port of h3d.pass.DirShadowMap as h3d.pass.DefaultShadowMap uses it (Dynamic mode, autoShrink,
// SAMPLING_NONE): a depth-only pass from the directional light into a square target the caller
// sizes, which every shadowed lit program samples (shader3d.ms dirShadowAt). The same map, made
// with createSpot, is h3d.pass.SpotShadowMap's: the shadowing spot's own map and shadow block half
// (shader3d.ms spotShadowAt), and with createCube h3d.pass.PointShadowMap's, one layer per cube
// face (shader3d.ms cubeShadowAt).

import { PassState, passState } from "../gpu/door";
import { DrawItem } from "./draw";
import { ShadowKind, DirShadowMap, stopOnClosed } from "./dirShadowMap/state";
import { drawSunShadows } from "./dirShadowMap/sun";
import { drawSpotShadows } from "./dirShadowMap/spot";
import { drawCubeShadows } from "./dirShadowMap/cube";

export { ShadowSamplingKind } from "./shadowSamplingKind";
export {
	ShadowKind,
	ShadowMode,
	CascadeBoxNear,
	DirShadowMap,
	isClosed,
} from "./dirShadowMap/state";
export {
	ShadowError,
	DIR_SHADOW_UNIFORM_LENGTH,
	DEFAULT_SHADOW_BIAS,
	create,
	createSpot,
	createCube,
	closeDirShadow,
} from "./dirShadowMap/lifetime";
export {
	setCascades,
	setShadowMode,
	invalidateStatic,
	redrawsStatic,
	frameCasters,
} from "./dirShadowMap/settings";
export { lightBasis } from "./dirShadowMap/lightSpace";
export {
	ShadowRange,
	shadowBounds,
	rangedShadowBounds,
	staticShadowBounds,
} from "./dirShadowMap/sunBox";
export { carryShadows } from "./dirShadowMap/block";
export { castsAll, castersClamp, casterState, sceneTexture } from "./dirShadowMap/layers";
export { staleLayers } from "./dirShadowMap/cached";
export { SunLayers, packSun } from "./dirShadowMap/sun";
export { packCubes } from "./dirShadowMap/cube";

function stopOnPassOpen(): void {
	console.log("void3d: the shadow pass with a pass already open; it would nest inside it");
	unreachable;
}

// DirShadowMap.draw, or SpotShadowMap.draw (SpotShadowMap.hx:107-171) for a map made with
// createSpot: the shadowing spot's perspective view-projection, or a cleared map with no shadow
// when no spot of the light block casts.
export function drawShadows(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
): int32 {
	if (shadow.closed) { stopOnClosed("drawShadows"); }
	if (passState() != PassState.None) { stopOnPassOpen(); }
	return match (shadow.kind) {
		ShadowKind.Sun => drawSunShadows(shadow, items, camera, lights),
		ShadowKind.Spot => drawSpotShadows(shadow, items, lights),
		ShadowKind.Cube => drawCubeShadows(shadow, items, lights),
	};
}
