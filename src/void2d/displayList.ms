// The display list: the flat POD stream the tree walk writes and the GPU replays.
//
// Nothing here touches the GPU. `draw.ms` records into these two arrays while the tree is
// walked, and `batcher.c` replays them once, at the end of the bracket. That is the whole
// point of the layer: a frame becomes data, so every claim in VOID2D.md "Frame shape" and
// "Order and batching" — painter's order, one upload per bracket, what broke a batch, what
// a culled subtree contributed — is a statement about an array that can be asserted with no
// GPU at all (docs/TESTING.md "T1").
//
// The streams:
//   - `points`, 8 floats per vertex (x y u v r g b a) in WORLD space, each stored once, and
//     `indices`, the points a triangle list draws, as h2d.Graphics keeps them (Graphics.hx:33).
//     A command, a lane and a node's range count the indices, "vertices" in their names.
//   - `uiInstances` and `spriteInstances`, P2's two instance streams, in LOCAL space with the
//     affine carried per instance — which is what lets the SDF be re-derived in local space
//     and survive rotation. Separate rather than one wide record, because guardrail 8 says a
//     sprite must not pay for the UI pipeline, and 31 words to record 16 is paying.
//   - `commands`, COMMAND_FLOATS floats per command, fixed width. A fixed width costs a few
//     zero fields on a scissor and buys an index that is arithmetic rather than a scan —
//     and a snapshot whose lines are all the same shape.
//
// The colour pipeline (a 4x4 matrix, an add and a chroma key: 24 floats) is the bulk of a
// command and is the identity almost everywhere, so it lives in its own table and a command
// carries an index into it, or NO_EFFECT. The active rotated clip adds two projection
// intervals, a rounded Mask its own frame and four corner radii; axis-aligned clips stay in
// the hardware scissor.

export * from "./commandFields";
export {
	CommandKind, BreakReason, Pipeline, breakReasonName, commandKindName,
} from "./displayList/kinds";
export {
	EFFECT_FLOATS, SHADER_BLOCK_FLOATS, VERTEX_FLOATS, NO_EFFECT, EFFECT_GRADIENT_META,
	EFFECT_GRADIENT_PARAMS, EFFECT_GRADIENT_COLOR0, EFFECT_GRADIENT_COLOR1, EFFECT_GRADIENT_COLOR2,
	EFFECT_GRADIENT_STOPS, EFFECT_GRADIENT_RAMP, GRADIENT_MAX_STOPS, GRADIENT_RAMP_FLOATS,
} from "./displayList/rowFields";
export {
	RoundClip, NO_ROUND_CLIP, Clip, NO_CLIP, EMPTY_CLIP, MaskClip, NO_MASK_CLIP, NO_MASK,
	PaintState, PaintIndex, ScopeRecord, NO_DEPTH, NO_PAINT,
} from "./displayList/records";
export {
	SAVED_RUN_FLOATS, DrawContext2D, setContextIssuedHook, contextCount, create, twin, useContext,
	isDefaultContext, useDefaultContext, currentContext, retireContext, resetContext, contextSerial,
} from "./displayList/context";
export {
	commandCount, targetCommandCount, targetDepth, targetCommandField, effectCount,
	shaderBlockCount, shaderBlockField, vertexCount, pointCount, commandField, commandView,
	targetCommandView, effectField, effectMatrix, vertexField, uiInstanceCount, spriteInstanceCount,
	uiInstanceWord, uiInstanceField, uiInstanceChannel, spriteInstanceField, instanceUploadBytes,
	uiModeCount, drawCommandCount,
} from "./displayList/streamReads";
export { pushScope, resolveScopes, scopeRow, scopeDeep, pushMaskClip, maskClipAt } from "./displayList/scopes";
export {
	limitWrites, unlimitWrites, writesLimited, refuseWrites, writesRefused, uiWritesSpilled,
	uploaded, saveRange, beginSegments, endSegments, noteRange, skipUiInstances, shareEffectRow,
	shareBlockRow,
} from "./displayList/patch";
export {
	NO_REPAINT, recordPaint, markPaintState, paintStateIn, paintStateOf, paintStartOf, paintEndOf,
	setSpliceSource, currentSpliceSource, copyUiInstances, copyPainted, reserveAsIn,
} from "./displayList/painted";
export { MeshRoom, pushVertex, repeatVertex, reserveMesh } from "./displayList/vertices";
export {
	NO_INSTANCE_CLIP, pushUiInstance, pushUiInstancePart, pushGlyphInstance, recolourUiInstance,
	reserveUiInstances, roomForUiInstances,
} from "./displayList/uiInstances";
export { pushSpriteInstance, putSpriteInstance } from "./displayList/spriteInstances";
export { pushEffect, pushGradientEffect } from "./displayList/effects";
export {
	MAX_APP_TEXTURES, SHADER_TEXTURE_FLOATS, AppTexture, readAppTexture, writeAppTexture,
	shaderRowView, shaderRowSampler, pushShaderBlock,
} from "./displayList/shaderBlocks";
export {
	Program2D, PROGRAMS_2D, BLEND_MODES, PIPELINE_TARGETS, DEEP_SCREEN, commandTarget, PIPELINE_SLOTS, pipelineSlot, shaderPipelineSlot,
	commandPipelineSlot, wantedPipelineSlots, pipelineWanted, wantPipelineSlot, commandProgram,
	commandProjective, commandHomography,
} from "./displayList/pipelineSlots";
export {
	refuseSpriteJoin, pipelineAt, runOffset, runCount, spriteRunsJoin, wantJoinedSprites,
} from "./displayList/runs";
export {
	lanesReorderable, layLanes, laneSourceHolding, laneOutputOf, laneOffsetOf, laneSourceOffsetOf,
} from "./displayList/lanes";
export {
	instanceClipped, samplerIndex, recordDraw, recordProjectiveDraw, recordUiDraw, recordSpriteDraw,
	recordClip, restateClip, scissorFormsDiffer, recordBlur,
} from "./displayList/commands";
export {
	setRenderTargetMode, renderTargetScaleNow, beginTargetList, endTargetList,
} from "./displayList/targets";
