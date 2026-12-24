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
export { inScope, enterCamera, clipCamera, enterScope, leaveScope } from "./draw/scopes";
export {
	paintIndex, resumePaint, continuesLike, carried, continueAfter, reopenLast, endPatch,
} from "./draw/resume";
export {
	drawRect, drawImage, fillQuad, imageQuad, imageQuadUV, FRINGE_HALF_WIDTH, EDGE_FLOATS,
	EDGE_NORMAL_BEFORE, EDGE_NORMAL_AFTER, EDGE_SHIFT, EDGE_LIMIT_BEFORE, EDGE_LIMIT_AFTER, EDGE_UV,
	drawMeshRange,
} from "./draw/vertices";
export {
	drawSpriteAffine, rewriteSprite, beginSprites, appendSprite, drawUiInstance, drawUiInstancePart,
	instancePartsAvailable, useGlyphRun, glyphPageView, uiInstancingAvailable, originXOffset,
	originYOffset, spriteInstancingAvailable,
} from "./draw/instances";
import {
	void2dSetup, void2dWhiteView, void2dSetDpiScale, void2dFrameBegin, void2dGlyphUploadCount,
	void2dGlyphUploadBytes, void2dSetTextGamma, void2dReplay, void2dReplayTargets, void2dReplayList,
	void2dDrawCallCount, void2dUploadCount, void2dUploadBytes, void2dBuffersAlive,
	void2dVertexBufferBytes, void2dDroppedFrames, void2dAtlasImagesAlive, void2dFrameEnd,
	void2dFrameSerial, void2dFailPendingTargets, void2dRememberContext, void2dActivateContext,
} from "./batcher";
import { scissorMin, scissorMax, growthTarget as growthTargetOf } from "./coverage";
import { setCommitHook } from "../gpu/frameCommit";
import { void2dGlyphPageCount } from "./glyph";
import { beginGlyphFrame, setSdfRegime } from "./labelText";
import { gammaRatios, DEFAULT_TEXT_GAMMA, DEFAULT_TEXT_CONTRAST } from "./textGamma";
import {
	CommandKind, BreakReason, COMMAND_FLOATS, CMD_KIND, CMD_PIPELINE, NO_SHADER, samplerIndex,
	DrawContext2D, currentContext, useContext, useDefaultContext, isDefaultContext, uploaded,
	spriteInstanceCount, uiInstanceCount, resetContext, commandCount, targetCommandCount,
	effectCount, vertexCount, pointCount, drawCommandCount, Pipeline, resolveScopes,
	wantPipelineSlot, wantJoinedSprites, commandPipelineSlot,
} from "./displayList";
import { Color } from "./types";
import {
	PassState, PixelFormat, passState, frameIndex, endPass, imageAlive, viewAlive,
	beginScreenPassWith,
} from "../gpu/door";
import { doorBeginColorPass, doorBlankScreenPass } from "../gpu/doorGpu.ms";
import { OpeningFill, openingFill } from "./openingFill";
when (voidProfiler) {
	import { profilerSetup, profilerCollect, profilerFrameOpened } from "./frameMarks";
}
import { BlendMode } from "../gpu/state";
import { RenderTarget } from "../gpu/target";
import { fbWidth, fbHeight } from "../host/gpu";
import { resolvePipelines } from "./draw/pipelines";
import { finishRecording } from "./draw/run";
import { clearEffect } from "./draw/effects";

export function drawCallCount(): int32 { return void2dDrawCallCount(); }
export function uploadCount(): int32 { return void2dUploadCount(); }
export function uploadBytes(): int32 { return void2dUploadBytes(); }
export function buffersAlive(): int32 { return void2dBuffersAlive(); }
export function vertexBufferBytes(): int32 { return void2dVertexBufferBytes(); }
export function droppedFrames(): int32 { return void2dDroppedFrames(); }

export function scissorMinDevice(edge: float32, scale: float32): int32 {
	return scissorMin(edge, scale);
}
export function scissorMaxDevice(edge: float32, scale: float32): int32 {
	return scissorMax(edge, scale);
}

export function atlasImagesAlive(): int32 { return void2dAtlasImagesAlive(); }
export function glyphUploadCount(): int32 { return void2dGlyphUploadCount(); }
export function glyphUploadBytes(): int32 { return void2dGlyphUploadBytes(); }

export function glyphPageCount(): int32 { return void2dGlyphPageCount(); }

export function setTextGamma(gamma: float32, contrast: float32): void {
	const r = gammaRatios(gamma);
	void2dSetTextGamma(r.r0, r.r1, r.r2, r.r3, contrast);
}

// `setup2d` registers this as the bridge's commit hook, so `commit()` already runs it and no
// frame has to call it. Exported so a test can close a frame it never committed.
export function frameEnd(): void { void2dFrameEnd(); }

export function growthTarget(have: int32, need: int32): int32 {
	return growthTargetOf(have, need);
}

// Counted from the stream rather than from the GPU, so T1 can read them with no GPU at all.
export function recordedDrawCount(): int32 { return drawCommandCount(); }
export function recordedCommandCount(): int32 { return commandCount(); }
export function recordedVertexCount(): int32 { return vertexCount(); }

export function setup2d(): void {
	setCommitHook(void2dFrameEnd);
	void2dSetup();
	when (voidProfiler) { profilerSetup(); }
	when (voidSdfText) { setSdfRegime(true); }
	setTextGamma(DEFAULT_TEXT_GAMMA, DEFAULT_TEXT_CONTRAST);
}

// h2d has no DPI concept; void2d needs one because snapping and the pixel-exact text regime
// are stated per device pixel. The logical size is a float — the `as int32` truncation that
// put every glyph off-grid at DPI 1.25 and 1.5 is gone (VOID2D.md "Known defects").
export function begin2d(w: float32, h: float32, dpi: float32): void {
	useDefaultContext();
	beginContext(w, h, dpi);
}

export function openBracket(w: float32, h: float32, dpi: float32): void {
	const ctx: DrawContext2D = currentContext();
	if (ctx.prepared) {
		console.log(`void2d: record context ${ctx.id} before drawScreen consumed its prepared frame`);
		unreachable;
	}
	void2dSetDpiScale(dpi);
	when (voidProfiler) { profilerCollect(); }
	void2dFrameBegin();
	when (voidProfiler) { profilerFrameOpened(); }
	beginGlyphFrame(void2dFrameSerial());
	ctx.frameDpi = dpi;
	ctx.fbW = w;
	ctx.fbH = h;
	ctx.targetsFlushed = false;
	ctx.frameLive = true;
	ctx.originX = 0.0;
	ctx.originY = 0.0;
}

export function beginContext(w: float32, h: float32, dpi: float32): void {
	openBracket(w, h, dpi);
	startContext();
}

export function startContext(): void {
	const ctx: DrawContext2D = currentContext();
	if (ctx.prepared) {
		console.log(`void2d: reset context ${ctx.id} before drawScreen consumed its prepared frame`);
		unreachable;
	}
	resetContext();
	ctx.runOpen = false;
	ctx.runStart = 0;
	ctx.curPipeline = Pipeline.Ui;
	ctx.runReason = BreakReason.First;
	ctx.curView = void2dWhiteView();
	ctx.curBlend = BlendMode.Alpha;
	ctx.curSampler = samplerIndex(ctx.sceneSmooth, false);
	clearEffect();
	ctx.curShader = NO_SHADER;
	ctx.curBlock = 0;
	ctx.clipDepth = 0;
	while ((ctx.scopeDepths.length as int32) > 0) { ctx.scopeDepths.pop(); }
}

// Upload the frame and run every render-target pass. Called with NO pass open, before the
// swapchain pass is begun: that ordering is the phase's whole point, because a target pass
// opened inside the swapchain pass is what sokol asserts on.
export function flushTargets(): void {
	const ctx: DrawContext2D = currentContext();
	finishRecording();
	const l: DrawContext2D = currentContext();
	resolveScopes();
	const targets: int32 = l.targetsPending ? targetCommandCount() : 0;
	wantJoinedSprites(l.commands, commandCount(), -1);
	wantJoinedSprites(l.targetCommands, targets, -1);
	resolvePipelines();
	void2dSetDpiScale(l.frameDpi);
	l.targetsPending = false;
	if (isDefaultContext(l)) {
		ctx.frameLive = void2dReplayTargets(
			l.commands, commandCount(), l.targetCommands, targets,
			l.effects, effectCount(), l.blocks,
			l.scopeValues, l.scopeTotal,
			l.points, pointCount(), l.indices, vertexCount(),
			l.spriteInstances, spriteInstanceCount(),
			l.uiInstances, uiInstanceCount(),
		);
	} else {
		ctx.frameLive = void2dReplayList(
			l.id, l.commands, commandCount(), l.targetCommands, targets,
			l.effects, effectCount(), l.blocks,
			l.scopeValues, l.scopeTotal,
			l.points, pointCount(), l.indices, vertexCount(), l.uploadAll || l.dirtyVertices,
			l.spriteInstances, spriteInstanceCount(), l.uploadAll || l.dirtySprites,
			l.uiInstances, uiInstanceCount(),
			l.dirtyUi, l.uploadAll ? -1 : l.dirtyUiTotal,
		);
	}
	void2dRememberContext(l.id, l.frameLive);
	uploaded();
	ctx.targetsFlushed = true;
}

export function prepare(this ctx: DrawContext2D): void {
	if (ctx.prepared) {
		console.log(`void2d: prepare context ${ctx.id} again before drawScreen`);
		unreachable;
	}
	if (passState() != PassState.None) {
		console.log(`void2d: prepare context ${ctx.id} with a pass already open`);
		unreachable;
	}
	useContext(ctx);
	flushTargets();
	ctx.screenCursor = 0;
	ctx.openingPass = 0;
	ctx.prepared = true;
	ctx.preparedFrame = frameIndex();
}

// Opens the screen pass over the prepared list, cleared to the colour its opening boxes would
// cover it with; the first replay leaves them out if nothing else has drawn in the pass by then.
export function beginScreen(this ctx: DrawContext2D, clear: Color, folds: boolean): void {
	if (!ctx.prepared) {
		console.log(`void2d: beginScreen context ${ctx.id} with no prepared frame`);
		unreachable;
	}
	const fill: OpeningFill = openingFill(
		ctx.commands, folds ? ctx.commandTotal : 0, ctx.scopeValues, ctx.scopeTotal, ctx.uiInstances,
		{ width: fbWidth(), height: fbHeight(), dpi: ctx.frameDpi }, clear,
	);
	beginScreenPassWith(fill.color.r, fill.color.g, fill.color.b, fill.color.a);
	ctx.openingInstances = fill.instances;
	ctx.openingPass = doorBlankScreenPass();
}

function requireScreenDraw(ctx: DrawContext2D, call: string): void {
	if (!ctx.prepared) {
		console.log(`void2d: ${call} context ${ctx.id} with no prepared frame`);
		unreachable;
	}
	if (passState() != PassState.Screen) {
		console.log(`void2d: ${call} context ${ctx.id} outside a screen pass`);
		unreachable;
	}
	if (ctx.preparedFrame != frameIndex()) {
		console.log(`void2d: ${call} context ${ctx.id} after its prepared frame expired`);
		unreachable;
	}
	const screenW: int32 = fbWidth();
	const screenH: int32 = fbHeight();
	if (!(ctx.frameDpi > 0.0) || !Number.isFinite(ctx.frameDpi) ||
		ctx.fbW != (screenW as float32) / ctx.frameDpi ||
		ctx.fbH != (screenH as float32) / ctx.frameDpi) {
		console.log(`void2d: ${call} ${screenW}x${screenH} does not match prepared ` +
			`${ctx.fbW}x${ctx.fbH} at DPI ${ctx.frameDpi}`);
		unreachable;
	}
}

export function drawScreen(this ctx: DrawContext2D): void {
	requireScreenDraw(ctx, "drawScreen");
	ctx.prepared = false;
	useContext(ctx);
	end2d();
	ctx.screenCursor = 0;
}

export function drawScreenUntil(this ctx: DrawContext2D, boundary: int32): void {
	requireScreenDraw(ctx, "drawScreenUntil");
	if (boundary < ctx.screenCursor || boundary > ctx.commandTotal) {
		console.log(`void2d: drawScreenUntil context ${ctx.id} at command ${boundary}, ` +
			`outside ${ctx.screenCursor}..${ctx.commandTotal}`);
		unreachable;
	}
	useContext(ctx);
	replayScreen(ctx, ctx.screenCursor, boundary);
	ctx.screenCursor = boundary;
}

export function drawTarget(this ctx: DrawContext2D, target: RenderTarget, clear: Color): void {
	if (!ctx.prepared) {
		console.log(`void2d: drawTarget context ${ctx.id} with no prepared frame`);
		unreachable;
	}
	if (passState() != PassState.None) {
		console.log(`void2d: drawTarget context ${ctx.id} with a pass already open`);
		unreachable;
	}
	if (ctx.preparedFrame != frameIndex()) {
		console.log(`void2d: drawTarget context ${ctx.id} after its prepared frame expired`);
		unreachable;
	}
	if (ctx.screenCursor > 0) {
		console.log(`void2d: drawTarget context ${ctx.id} after drawScreenUntil`);
		unreachable;
	}
	target.requireCurrent("drawTarget");
	if (target.format != PixelFormat.Rgba8 || target.width <= 0 || target.height <= 0 ||
		target.image == 0 || target.attachment == 0) {
		console.log("void2d: drawTarget needs an allocated Rgba8 target " +
			"with a positive pixel size");
		unreachable;
	}
	if (!imageAlive(target.image) || !viewAlive(target.attachment)) {
		console.log("void2d: drawTarget on a render target that was released");
		unreachable;
	}
	if (!(ctx.frameDpi > 0.0) || !Number.isFinite(ctx.frameDpi) ||
		ctx.fbW != (target.width as float32) / ctx.frameDpi ||
		ctx.fbH != (target.height as float32) / ctx.frameDpi) {
		console.log(`void2d: drawTarget ${target.width}x${target.height} does not match prepared ` +
			`${ctx.fbW}x${ctx.fbH} at DPI ${ctx.frameDpi}`);
		unreachable;
	}
	for (let i: int32 = 0; i < ctx.commandTotal; i++) {
		const base: int32 = i * COMMAND_FLOATS;
		if ((ctx.commands[base + CMD_KIND] as int32) != (CommandKind.Draw as int32)) { continue; }
		const program: int32 = ctx.commands[base + CMD_PIPELINE] as int32;
		wantPipelineSlot(commandPipelineSlot(program, ctx.commands, base, 1));
	}
	wantJoinedSprites(ctx.commands, ctx.commandTotal, 1);
	resolvePipelines();
	ctx.prepared = false;
	useContext(ctx);
	doorBeginColorPass(target.attachment,
		clear.r * clear.a, clear.g * clear.a, clear.b * clear.a, clear.a);
	end2d();
	endPass();
}

export function end2d(): void {
	const ctx: DrawContext2D = currentContext();
	finishRecording();
	if (targetCommandCount() > 0 && !ctx.targetsFlushed) {
		void2dFailPendingTargets();
		return;
	}
	replayScreen(ctx, ctx.screenCursor, commandCount());
}

function replayScreen(l: DrawContext2D, from: int32, to: int32): void {
	if (to <= from) { return; }
	void2dSetDpiScale(l.frameDpi);
	if (!void2dActivateContext(l.id)) { return; }
	const covered: boolean = from == 0 && l.openingPass != 0 &&
		l.openingPass == doorBlankScreenPass();
	void2dReplay(
		l.commands[from * COMMAND_FLOATS..to * COMMAND_FLOATS], to - from, from,
		l.effects, effectCount(), l.blocks,
		l.scopeValues, l.scopeTotal,
		l.points, l.indices, l.spriteInstances, l.uiInstances,
		l.fbW, l.fbH, covered ? l.openingInstances : 0,
	);
}

// Counted from the stream rather than from the GPU, so T1 reads them with no GPU at all.
export function recordedUiInstanceCount(): int32 { return uiInstanceCount(); }
export function recordedSpriteInstanceCount(): int32 { return spriteInstanceCount(); }
