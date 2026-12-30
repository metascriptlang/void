// Port of h3d.scene.Renderer: what every renderer does, and no look of its own.
//
// Heaps' base Renderer walks nothing and draws nothing (render() is abstract); it owns the
// named PassLists, sorts them and gives subclasses setTarget/copy. Here the same core owns the
// pass lists (Opaque, Alpha back to front, Additive), the scene's camera and light uniform
// blocks, the frame's time (RenderContext.time, the `global.time` shaders read), the screen
// triangle every ScreenFx draws, and the GPU context bookkeeping. A preset
// (pixelArtRenderer.ms, as fwd.Renderer / pbr.Renderer are in Heaps) owns targets and passes
// and calls beginFrame, drawPassLists (or drawPhase, one list at a time, as Heaps'
// renderPass) and drawScreen in its own order, between openPrepare,
// closePrepare and openScreen, which hold its two halves to one sokol frame.
//
// It takes the list of items and the camera block, never a scene (docs/VOID3D.md, Porting
// rules); the items' meshes and materials live in the DrawContext it was made on. It draws each
// material's program key in its preset: the core's, or the one a preset makes it with.

when (voidCpu) {
	import { refuseCpuBuild } from "./refuseCpuBuild";
	refuseCpuBuild();
}

export { beginFrame } from "./renderer/frame";
export { RendererError, castError } from "./renderer/errors";
export { ToneMode, Renderer, sceneDepthFormat, isClosed } from "./renderer/state";
export {
	attachEnvironment,
	setElapsedTime,
	setTimeWrap,
	setToneMode,
	setExposure,
	setFog,
	setCameraPosition,
	setCameraView,
} from "./renderer/settings";
export {
	markChanged,
	needsFrame,
	openPrepare,
	closePrepare,
	keepPrepared,
	openScreen,
	releasePrepared,
} from "./renderer/prepared";
export { pickMeshLods } from "./renderer/meshLods";
export {
	attachShadow,
	attachSpotShadow,
	attachCubeShadow,
	drawShadowPass,
} from "./renderer/shadows";
export {
	drawPassLists,
	drawPhase,
	drawDecals,
	phaseCount,
	phaseReads,
	drawScreen,
} from "./renderer/passes";
export { fadesWithDistance, readsFrameTime } from "./renderer/itemChecks";
export { cookieMapOf } from "./renderer/lightChecks";
export { frameTime, exposureMultiplier } from "./renderer/frameBlocks";
export { RENDERER_UNIFORM_LENGTH, create, createDrawing, closeRenderer } from "./renderer/lifetime";
