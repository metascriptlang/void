// Port of h3d.pass.DirShadowMap as h3d.pass.DefaultShadowMap uses it (Dynamic mode, autoShrink,
// SAMPLING_NONE): a depth-only pass from the directional light into a square target the caller
// sizes, which every shadowed lit program samples (shader3d.ms dirShadowAt). The same map, made
// with createSpot, is h3d.pass.SpotShadowMap's: the shadowing spot's own map and shadow block half
// (shader3d.ms spotShadowAt), and with createCube h3d.pass.PointShadowMap's, one layer per cube
// face (shader3d.ms cubeShadowAt).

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
export { drawShadows } from "./dirShadowMap/draw";
