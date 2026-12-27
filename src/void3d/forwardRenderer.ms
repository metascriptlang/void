// h3d.scene.fwd.Renderer on the core, then h3d.pass.Copy to the swapchain. The scene gets its own
// colour and depth targets: the Android swapchain has no depth buffer (bridgeAndroid.c). An HDR
// preset (createHdr) draws the scene into an Rgba16f target and tone maps it into the colour
// target, as h3d.scene.pbr.Renderer draws into `hdr` and runs its ToneMapping ScreenFx into `ldr`.

export {
	ForwardRenderer,
	ForwardError,
	FORWARD_UNIFORM_LENGTH,
	FORWARD_OUTLINE_UNIFORM_LENGTH,
	FORWARD_HDR_UNIFORM_LENGTH,
	FORWARD_LAYOUT,
	FORWARD_HDR_LAYOUT,
	sceneLayout,
	isClosed,
} from "./forwardRenderer/state";
export { create, createHdr, createHdrWhere, closeForward } from "./forwardRenderer/lifetime";
export {
	setBackground,
	setSky,
	setBloom,
	setFxaa,
	setScalableAo,
	setReverseDepth,
	setOcclusionCulling,
	setEffects,
	writeEffect,
	setOutlineBlend,
	setOutlineSettings,
} from "./forwardRenderer/settings";
export { TailStage, tailStageCount, tailStageAt } from "./forwardRenderer/tail";
export {
	prepareFrame,
	recompose,
	endPrepared,
	precompileFrame,
	renderFrame,
} from "./forwardRenderer/frame";
export {
	drawToScreen,
	drawOverScreen,
	drawToScreenScaled,
	drawOverScreenScaled,
	depthSeen,
	drawDepthToScreen,
} from "./forwardRenderer/toScreen";
