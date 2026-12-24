// Void 2D emitter — turns the tree walk into a display list and nothing else.
//
// Before P1 this file issued sokol calls as the tree was walked: every state change was a
// flush, every Label and Graphics owned an sg_buffer, and a Mask applied a scissor on the
// spot. Now it appends to the two streams in displayList.ms and `end2d()` hands the whole
// frame to `void2dReplay` once. The only sokol calls left here are the ones that are not
// drawing — creating a render target, opening a pass — and those are the host's, not the
// walk's.
//
// A batch ends when the state the replay would have to change ends: a different view, blend,
// sampler or colour pipeline. The reason is recorded with the command, so a T1 snapshot says
// `break: view` rather than leaving a count to be explained.

export { premultipliedBlend, preparePipelines } from "./draw/pipelines";
export { finishRecording, splitRun, closeLaneRun, restoreLaneRun } from "./draw/run";
export { setEffect, setGradientEffect } from "./draw/effects";
export {
	setShader, clearShader, setSceneSmooth, sceneSmoothDefault, setSampler, setHomography,
	projecting, clearHomography,
} from "./draw/state";
export { currentRenderScale, beginTarget, endTarget, blurPass } from "./draw/targets";
export { roundClipOf } from "./draw/roundClip";
export { clipIntersectsQuad, pushClip, pushRoundedClip, popClip } from "./draw/clip";
export { inScope, enterCamera, clipCamera, enterScope, leaveScope, enterDepth, leaveDepth } from "./draw/scopes";
export {
	paintIndex, resumePaint, continuesLike, carried, continueAfter, reopenLast, endPatch,
} from "./draw/resume";
export {
	drawRect, drawImage, fillQuad, imageQuad, imageQuadUV, FRINGE_HALF_WIDTH, EDGE_FLOATS,
	EDGE_NORMAL_BEFORE, EDGE_NORMAL_AFTER, EDGE_SHIFT, EDGE_LIMIT_BEFORE, EDGE_LIMIT_AFTER, EDGE_UV,
	drawMeshRange, placeMesh,
} from "./draw/vertices";
export {
	drawSpriteAffine, rewriteSprite, beginSprites, appendSprite, drawUiInstance, drawUiInstancePart,
	instancePartsAvailable, useGlyphRun, glyphPageView, uiInstancingAvailable, originXOffset,
	originYOffset, spriteInstancingAvailable,
} from "./draw/instances";
export {
	setTextGamma, frameEnd, setup2d, begin2d, openBracket, beginContext, startContext,
} from "./draw/bracket";
export {
	flushTargets, prepare, beginScreen, drawScreen, drawScreenUntil, drawTarget, end2d,
} from "./draw/replay";
export {
	drawCallCount, uploadCount, uploadBytes, buffersAlive, vertexBufferBytes, droppedFrames,
	scissorMinDevice, scissorMaxDevice, atlasImagesAlive, glyphUploadCount, glyphUploadBytes,
	glyphPageCount, growthTarget, recordedDrawCount, recordedCommandCount, recordedVertexCount,
	recordedUiInstanceCount, recordedSpriteInstanceCount,
} from "./draw/counters";
