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
import {
	void2dSetup, void2dWhiteView, void2dSetDpiScale, void2dFrameBegin, void2dGlyphPageView,
	void2dGlyphUploadCount, void2dGlyphUploadBytes, void2dSetTextGamma, void2dReplay,
	void2dReplayTargets, void2dReplayList, void2dDrawCallCount, void2dUploadCount,
	void2dUploadBytes, void2dBuffersAlive, void2dVertexBufferBytes, void2dDroppedFrames,
	void2dAtlasImagesAlive, void2dFrameEnd, void2dFrameSerial, void2dFailPendingTargets,
	void2dRememberContext, void2dActivateContext,
} from "./batcher";
import { scissorMin, scissorMax, growthTarget as growthTargetOf } from "./coverage";
import { setCommitHook } from "../gpu/frameCommit";
import { void2dGlyphPageCount } from "./glyph";
import { beginGlyphFrame, setSdfRegime } from "./labelText";
import { GlyphPageHandle } from "./glyphAtlas";
import { gammaRatios, DEFAULT_TEXT_GAMMA, DEFAULT_TEXT_CONTRAST } from "./textGamma";
import { UiInstance } from "./instance";
import {
	CommandKind, BreakReason, COMMAND_FLOATS, VERTEX_FLOATS, NO_EFFECT, CMD_KIND, CMD_BREAK,
	CMD_BLEND, CMD_SAMPLER, CMD_EFFECT, CMD_PIPELINE, CMD_SHADER, CMD_SHADER_BLOCK, NO_SHADER,
	samplerIndex, DrawContext2D, currentContext, useContext, useDefaultContext, isDefaultContext,
	uploaded, spriteInstanceCount, uiInstanceCount, pushUiInstance, pushUiInstancePart,
	resetContext, commandCount, targetCommandCount, effectCount, vertexCount, pointCount,
	drawCommandCount, pushVertex as pushVertexRaw, repeatVertex, commandHomography, Pipeline,
	NO_CLIP, NO_MASK, PaintIndex, maskClipAt, scopeRow, resolveScopes, pushSpriteInstance,
	putSpriteInstance, pipelineAt, runOffset, commandView, wantPipelineSlot, wantJoinedSprites,
	commandPipelineSlot,
} from "./displayList";
import { Bounds2D, Vec2, Color, Tile, Transform2D } from "./types";
import { identityHomography } from "./homography";
import { sqrtf } from "../math/mat4";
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
import { finishRecording, useRun } from "./draw/run";
import { clearEffect, restoreEffect } from "./draw/effects";
import { currentRenderScale } from "./draw/targets";
import { clipping, clipOf } from "./draw/clip";

function pushVertex(
	x: float32, y: float32, u: float32, v: float32,
	r: float32, g: float32, b: float32, a: float32,
): int32 {
	const ctx: DrawContext2D = currentContext();
	return pushVertexRaw(x - ctx.originX, y - ctx.originY, u, v, r, g, b, a);
}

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
export function glyphPageView(handle: GlyphPageHandle): uint32 {
	return void2dGlyphPageView(handle as int32);
}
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

export function paintIndex(): PaintIndex {
	const ctx: DrawContext2D = currentContext();
	const l: DrawContext2D = ctx;
	return {
		commands: l.commandTotal,
		effects: l.effectTotal,
		blocks: l.blockTotal,
		points: l.pointTotal,
		vertices: l.vertexTotal,
		uiInstances: l.uiInstanceTotal,
		spriteInstances: l.spriteInstanceTotal,
		runOpen: ctx.runOpen,
		runStart: ctx.runStart,
		pipeline: ctx.curPipeline,
		reason: ctx.runReason,
		view: ctx.curView,
		blend: ctx.curBlend,
		sampler: ctx.curSampler,
		effect: ctx.curEffect,
		shader: ctx.curShader,
		block: ctx.curBlock,
		mask: clipping(ctx) ? ctx.maskIndices[ctx.clipDepth - 1] : NO_MASK,
		scope: l.scopeNow,
	};
}

export function resumePaint(p: PaintIndex): void {
	const ctx: DrawContext2D = currentContext();
	const l: DrawContext2D = currentContext();
	l.commandTotal = p.commands;
	l.effectTotal = p.effects;
	l.blockTotal = p.blocks;
	l.pointTotal = p.points;
	l.vertexTotal = p.vertices;
	l.uiInstanceTotal = p.uiInstances;
	l.spriteInstanceTotal = p.spriteInstances;
	ctx.runOpen = p.runOpen;
	ctx.runStart = p.runStart;
	ctx.curPipeline = p.pipeline;
	ctx.runReason = p.reason;
	ctx.curView = p.view;
	ctx.curBlend = p.blend;
	ctx.curSampler = p.sampler;
	restoreEffect(p.effect);
	ctx.curShader = p.shader;
	ctx.curBlock = p.block;
	ctx.curHomography = identityHomography();
	l.scopeNow = p.scope;
	ctx.originX = 0.0;
	ctx.originY = 0.0;
	if (p.mask == NO_MASK) {
		ctx.clipDepth = 0;
		l.clip = NO_CLIP;
		return;
	}
	ctx.clipStack[0] = maskClipAt(p.mask);
	ctx.maskIndices[0] = p.mask;
	ctx.clipDepth = 1;
	l.clip = clipOf(ctx.clipStack[0]);
}

function streamOf(p: PaintIndex, pipeline: Pipeline): int32 {
	return match (pipeline) {
		Pipeline.Sprite => p.spriteInstances,
		Pipeline.Ui => p.uiInstances,
		Pipeline.Vertex => p.vertices,
	};
}

export function continuesLike(old: DrawContext2D, start: PaintIndex, end: PaintIndex): boolean {
	const ctx: DrawContext2D = currentContext();
	if (start.effect != NO_EFFECT || end.effect != NO_EFFECT || ctx.curEffect != NO_EFFECT) {
		return false;
	}
	if (start.shader != NO_SHADER || end.shader != NO_SHADER || ctx.curShader != NO_SHADER) {
		return false;
	}
	if (start.commands != end.commands || start.effects != end.effects ||
			start.blocks != end.blocks) {
		return false;
	}
	if (ctx.runOpen != start.runOpen || ctx.curPipeline != start.pipeline ||
			ctx.curView != start.view) {
		return false;
	}
	if (ctx.curBlend != start.blend || ctx.curSampler != start.sampler) { return false; }
	const l: DrawContext2D = currentContext();
	const cursor: int32 = match (ctx.curPipeline) {
		Pipeline.Sprite => l.spriteInstanceTotal,
		Pipeline.Ui => l.uiInstanceTotal,
		Pipeline.Vertex => l.vertexTotal,
	};
	const emptyThen: boolean = start.runStart == streamOf(start, start.pipeline);
	if ((ctx.runStart == cursor) != emptyThen) { return false; }
	if (scopeRow(l, l.scopeNow) != scopeRow(old, start.scope)) { return false; }
	const maskNow: int32 = clipping(ctx) ? ctx.maskIndices[ctx.clipDepth - 1] : NO_MASK;
	if (maskNow == NO_MASK || start.mask == NO_MASK) { return maskNow == start.mask; }
	return ctx.clipStack[ctx.clipDepth - 1] == old.masks[start.mask];
}

export function carried(pi: PaintIndex, first: PaintIndex, at: PaintIndex): PaintIndex {
	const reopened: boolean = pi.pipeline != first.pipeline || pi.runStart != first.runStart ||
		pi.reason != first.reason;
	return {
		commands: pi.commands - first.commands + at.commands,
		effects: pi.effects - first.effects + at.effects,
		blocks: pi.blocks - first.blocks + at.blocks,
		points: pi.points - first.points + at.points,
		vertices: pi.vertices - first.vertices + at.vertices,
		uiInstances: pi.uiInstances - first.uiInstances + at.uiInstances,
		spriteInstances: pi.spriteInstances - first.spriteInstances + at.spriteInstances,
		runOpen: pi.runOpen,
		runStart: reopened
			? pi.runStart - streamOf(first, pi.pipeline) + streamOf(at, pi.pipeline)
			: at.runStart,
		pipeline: pi.pipeline,
		reason: reopened ? pi.reason : at.reason,
		view: pi.view,
		blend: pi.blend,
		sampler: pi.sampler,
		effect: pi.effect,
		shader: pi.shader,
		block: pi.block,
		mask: at.mask,
		scope: at.scope,
	};
}

export function continueAfter(start: PaintIndex, end: PaintIndex, at: PaintIndex): void {
	const ctx: DrawContext2D = currentContext();
	const reopened: boolean = end.pipeline != start.pipeline || end.runStart != start.runStart ||
		end.reason != start.reason;
	ctx.runOpen = end.runOpen;
	ctx.curPipeline = end.pipeline;
	ctx.curView = end.view;
	ctx.curBlend = end.blend;
	ctx.curSampler = end.sampler;
	if (reopened) {
		ctx.runStart = end.runStart - streamOf(start, end.pipeline) + streamOf(at, end.pipeline);
		ctx.runReason = end.reason;
	}
}

export function reopenLast(): void {
	const ctx: DrawContext2D = currentContext();
	const l: DrawContext2D = currentContext();
	const last: int32 = l.commandTotal - 1;
	const base: int32 = last * COMMAND_FLOATS;
	ctx.curPipeline = pipelineAt(l.commands, base);
	ctx.curView = commandView(last);
	ctx.curBlend = ((l.commands[base + CMD_BLEND] as int32) as BlendMode);
	ctx.curSampler = l.commands[base + CMD_SAMPLER] as int32;
	restoreEffect(l.commands[base + CMD_EFFECT] as int32);
	ctx.curShader = l.commands[base + CMD_SHADER] as int32;
	ctx.curBlock = l.commands[base + CMD_SHADER_BLOCK] as int32;
	ctx.curHomography = commandHomography(l.commands, base);
	ctx.runReason = (l.commands[base + CMD_BREAK] as int32) as BreakReason;
	ctx.runStart = runOffset(l.commands, base);
	ctx.runOpen = true;
	l.commandTotal = last;
}

export function endPatch(end: PaintIndex): void {
	const ctx: DrawContext2D = currentContext();
	resumePaint(end);
	ctx.runOpen = false;
}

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

function quad(
	view: uint32, premultiplied: boolean, blend: BlendMode,
	x: float32, y: float32, w: float32, h: float32, c: Color,
	u0: float32, v0: float32, u1: float32, v1: float32,
): void {
	useRun(Pipeline.Vertex, view, premultiplied, blend);
	const x1: float32 = x + w;
	const y1: float32 = y + h;
	const near: int32 = pushVertex(x, y, u0, v0, c.r, c.g, c.b, c.a);
	pushVertex(x1, y, u1, v0, c.r, c.g, c.b, c.a);
	const far: int32 = pushVertex(x1, y1, u1, v1, c.r, c.g, c.b, c.a);
	repeatVertex(near);
	repeatVertex(far);
	pushVertex(x, y1, u0, v1, c.r, c.g, c.b, c.a);
}

export function drawRect(pos: Vec2, size: Vec2, color: Color, blend: BlendMode): void {
	quad(void2dWhiteView(), false, blend, pos.x, pos.y, size.x, size.y, color, 0.0, 0.0, 1.0, 1.0);
}

export function drawImage(t: Tile, pos: Vec2, size: Vec2, tint: Color, blend: BlendMode): void {
	quad(t.source.view(), t.alphaPremultiplied, blend, pos.x, pos.y, size.x, size.y, tint,
		t.u0, t.v0, t.u1, t.v1);
}

// ===== world-space geometry from a retained local-space mesh =====

// A Label's glyphs and a Graphics' triangles are built once in LOCAL space and kept on the
// node. Before P1 each owned an sg_buffer and was drawn with an object matrix in the shader,
// which is why at most about 126 of them could exist at all. Now the mesh is transformed
// here and appended to the frame's stream, so any number of them share one buffer and one
// draw per state run. P2 gives the transform back to the GPU as a per-instance affine; until
// then the CPU does it, which is what the old dynamic path already did for every Rect.
export const FRINGE_HALF_WIDTH: float32 = 0.5;
export const EDGE_FLOATS: int32 = 11;
export const EDGE_NORMAL_BEFORE: int32 = 0;
export const EDGE_NORMAL_AFTER: int32 = 2;
export const EDGE_SHIFT: int32 = 4;
export const EDGE_LIMIT_BEFORE: int32 = 5;
export const EDGE_LIMIT_AFTER: int32 = 6;
export const EDGE_UV: int32 = 7;
const EDGE_MITER_LIMIT: float32 = 4.0;
const EDGE_PARALLEL: float32 = 0.0001;

struct Collapse {
	t: float32;
	extent: float32;
	coverage: float32;
}

// One edge line's move under its inset limit, in local units. Past the limit the body
// collapses to the centre line at coverage limit / reach and the fringe reaches one device
// pixel from it, so the tent sums to the thickness at any pixel phase.
function collapsed(t: float32, limit: float32, inward: boolean): Collapse {
	const reach: float32 = t < 0.0 ? -t : t;
	if (!(reach > limit) || reach <= 0.0) { return { t: t, extent: reach, coverage: 1.0 }; }
	const extent: float32 = inward ? limit : 2.0 * reach - limit;
	return { t: t * extent / reach, extent: extent, coverage: inward ? limit / reach : 1.0 };
}

struct EdgeMove {
	x: float32;
	y: float32;
	coverage: float32;
}

function normalScale(m: Transform2D, inverseDet: float32, nx: float32, ny: float32): float32 {
	const x: float32 = (m.d * nx - m.b * ny) * inverseDet;
	const y: float32 = (m.a * ny - m.c * nx) * inverseDet;
	return sqrtf(x * x + y * y);
}

function edgeMove(
	edges: float32[],
	e: int32,
	m: Transform2D,
	inverseDet: float32,
	worldPerDevice: float32,
): EdgeMove {
	const n1x: float32 = edges[e + EDGE_NORMAL_BEFORE];
	const n1y: float32 = edges[e + EDGE_NORMAL_BEFORE + 1];
	const n2x: float32 = edges[e + EDGE_NORMAL_AFTER];
	const n2y: float32 = edges[e + EDGE_NORMAL_AFTER + 1];
	const shift: float32 = edges[e + EDGE_SHIFT] * worldPerDevice;
	const inward: boolean = shift < 0.0;
	const along1: Collapse = collapsed(
		shift * normalScale(m, inverseDet, n1x, n1y), edges[e + EDGE_LIMIT_BEFORE], inward);
	const along2: Collapse = collapsed(
		shift * normalScale(m, inverseDet, n2x, n2y), edges[e + EDGE_LIMIT_AFTER], inward);
	const t1: float32 = along1.t;
	const t2: float32 = along2.t;
	const coverage: float32 =
		along1.coverage < along2.coverage ? along1.coverage : along2.coverage;
	const extent: float32 = along1.extent > along2.extent ? along1.extent : along2.extent;
	const det: float32 = n1x * n2y - n1y * n2x;
	let x: float32 = n1x * t1;
	let y: float32 = n1y * t1;
	if (det > EDGE_PARALLEL || det < -EDGE_PARALLEL) {
		x = (t1 * n2y - t2 * n1y) / det;
		y = (n1x * t2 - n2x * t1) / det;
	}
	const length: float32 = sqrtf(x * x + y * y);
	const longest: float32 = EDGE_MITER_LIMIT * extent;
	if (length > longest && length > 0.0) {
		x = x * longest / length;
		y = y * longest / length;
	}
	return { x: x, y: y, coverage: coverage };
}

// Where each vertex of the range being drawn was written, by its distance from the range's first one.
const written: int32[] = [];

export function drawMeshRange(
	mesh: float32[],
	edges: float32[],
	indices: int32[],
	indexOffset: int32,
	indexCount: int32,
	view: uint32,
	premultiplied: boolean,
	blend: BlendMode,
	world: Transform2D,
	alpha: float32,
): void {
	const upto: int32 = indexOffset + indexCount;
	if (indexCount <= 0 || upto > (indices.length as int32)) { return; }
	useRun(Pipeline.Vertex, view == 0 ? void2dWhiteView() : view, premultiplied, blend);
	const det: float32 = world.a * world.d - world.b * world.c;
	const scale: float32 = currentRenderScale();
	const extrudes: boolean = (edges.length as int32) > 0 && scale > 0.0 &&
		(det > EDGE_PARALLEL || det < -EDGE_PARALLEL);
	const inverseDet: float32 = extrudes ? 1.0 / det : 0.0;
	const worldPerDevice: float32 = extrudes ? 1.0 / scale : 0.0;
	const first: int32 = indices[indexOffset];
	written.length = 0;
	for (let k: int32 = indexOffset; k < upto; k++) {
		const at: int32 = indices[k] - first;
		if (at < (written.length as int32)) {
			repeatVertex(written[at]);
			continue;
		}
		const i: int32 = indices[k] * VERTEX_FLOATS;
		let lx: float32 = mesh[i];
		let ly: float32 = mesh[i + 1];
		let u: float32 = mesh[i + 2];
		let v: float32 = mesh[i + 3];
		let coverage: float32 = 1.0;
		const e: int32 = indices[k] * EDGE_FLOATS;
		if (extrudes && edges[e + EDGE_SHIFT] != 0.0) {
			const moved: EdgeMove = edgeMove(edges, e, world, inverseDet, worldPerDevice);
			lx = lx + moved.x;
			ly = ly + moved.y;
			u = u + edges[e + EDGE_UV] * moved.x + edges[e + EDGE_UV + 1] * moved.y;
			v = v + edges[e + EDGE_UV + 2] * moved.x + edges[e + EDGE_UV + 3] * moved.y;
			coverage = moved.coverage;
		}
		written.push(pushVertex(
			world.a * lx + world.c * ly + world.tx,
			world.b * lx + world.d * ly + world.ty,
			u,
			v,
			mesh[i + 4],
			mesh[i + 5],
			mesh[i + 6],
			mesh[i + 7] * alpha * coverage,
		));
	}
}

// ===== arbitrary-corner quads (for rotated/affine nodes; a=TL b=TR c=BR d=BL) =====

function quad4(
	view: uint32, premultiplied: boolean, blend: BlendMode, a: Vec2, b: Vec2, c: Vec2, d: Vec2,
	u0: float32, v0: float32, u1: float32, v1: float32, color: Color,
): void {
	useRun(Pipeline.Vertex, view, premultiplied, blend);
	const near: int32 = pushVertex(a.x, a.y, u0, v0, color.r, color.g, color.b, color.a);
	pushVertex(b.x, b.y, u1, v0, color.r, color.g, color.b, color.a);
	const far: int32 = pushVertex(c.x, c.y, u1, v1, color.r, color.g, color.b, color.a);
	repeatVertex(near);
	repeatVertex(far);
	pushVertex(d.x, d.y, u0, v1, color.r, color.g, color.b, color.a);
}

// One instanced sprite: the node's world affine, the origin its local bounds map to, and
// its local size. The shader rebuilds the corners, so the walk stops writing six transformed
// vertices and writes 64 unchanged bytes instead.
//
// colorAdd, no colorKey - so a node with one stays on the vertex path. That is a decision the
// caller makes, not a silent fallback: `spriteInstancingAvailable` is what render.ms asks.
export function drawSpriteAffine(
	view: uint32,
	premultiplied: boolean,
	blend: BlendMode,
	world: Transform2D,
	originX: float32,
	originY: float32,
	sizeX: float32,
	sizeY: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	beginSprites(view, premultiplied, blend);
	appendSprite(world, originX, originY, sizeX, sizeY, u0, v0, u1, v1, color);
}

export function rewriteSprite(
	index: int32,
	world: Transform2D,
	originX: float32,
	originY: float32,
	sizeX: float32,
	sizeY: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	putSpriteInstance(
		index, world.a, world.b, world.c, world.d, originX, originY, sizeX, sizeY,
		u0, v0, u1, v1, color,
	);
}

export function beginSprites(view: uint32, premultiplied: boolean, blend: BlendMode): void {
	useRun(Pipeline.Sprite, view == 0 ? void2dWhiteView() : view, premultiplied, blend);
}

export function appendSprite(
	world: Transform2D,
	originX: float32,
	originY: float32,
	sizeX: float32,
	sizeY: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	const ctx: DrawContext2D = currentContext();
	pushSpriteInstance(
		world.a, world.b, world.c, world.d,
		originX - ctx.originX, originY - ctx.originY, sizeX, sizeY,
		u0, v0, u1, v1,
		color,
	);
}

// One unified-UI instance: the node's world affine, the origin its local bounds map to, its
// local size, and the six lanes the modes share. The fragment stage re-derives the SDF in
// local space from these, so a rounded, bordered card at 37 degrees keeps its corner radius
// and its edge softness instead of having them baked in here.
//
// `mode` is a lane and not a pipeline - that is P2's whole thesis. A card, its label and its
// image differ by one float and stay in one run; the alternative is GPUI's per-kind pipelines,
// which is what forces its BoundsTree (guardrail 1).
//
// The modes that leave a lane unused pass zeros; `instance.ms` says which lane means what.
export function drawUiInstance(view: uint32, blend: BlendMode, inst: UiInstance): void {
	useRun(Pipeline.Ui, view == 0 ? void2dWhiteView() : view, false, blend);
	pushUiInstance(inst, originXOffset(), originYOffset());
}

export function drawUiInstancePart(
	view: uint32, blend: BlendMode, inst: UiInstance, part: Bounds2D,
): void {
	useRun(Pipeline.Ui, view == 0 ? void2dWhiteView() : view, false, blend);
	pushUiInstancePart(inst, part, originXOffset(), originYOffset());
}

// A clip on turned axes is the command's, and then an instance's own clip rect is not read.
export function instancePartsAvailable(): boolean {
	const ctx: DrawContext2D = currentContext();
	return ctx.clip.uMax <= ctx.clip.uMin;
}

export function useGlyphRun(view: uint32, blend: BlendMode): void {
	useRun(Pipeline.Ui, view == 0 ? void2dWhiteView() : view, false, blend);
}

export function uiInstancingAvailable(): boolean {
	const ctx: DrawContext2D = currentContext();
	return ctx.curEffect == NO_EFFECT;
}

// Counted from the stream rather than from the GPU, so T1 reads them with no GPU at all.
export function recordedUiInstanceCount(): int32 { return uiInstanceCount(); }
export function recordedSpriteInstanceCount(): int32 { return spriteInstanceCount(); }

// A filter records its subtree into an object-local target by subtracting the target's
// origin as each vertex is written. An instance carries its origin once, so the same
// subtraction applies there - and it has to be the same two numbers, or a filtered sprite
// lands somewhere else than a filtered anything else.
export function originXOffset(): float32 {
	const ctx: DrawContext2D = currentContext(); return ctx.originX; }
export function originYOffset(): float32 {
	const ctx: DrawContext2D = currentContext(); return ctx.originY; }

// True when the instanced path is legal for the state the emitter is in. The only thing that
// disqualifies it is a colour pipeline, which the sprite program does not have.
export function spriteInstancingAvailable(): boolean {
	const ctx: DrawContext2D = currentContext();
	return ctx.curEffect == NO_EFFECT;
}

export function fillQuad(a: Vec2, b: Vec2, c: Vec2, d: Vec2, color: Color, blend: BlendMode): void {
	quad4(void2dWhiteView(), false, blend, a, b, c, d, 0.0, 0.0, 1.0, 1.0, color);
}

export function imageQuad(
	t: Tile,
	a: Vec2,
	b: Vec2,
	c: Vec2,
	d: Vec2,
	color: Color,
	blend: BlendMode,
): void {
	quad4(t.source.view(), t.alphaPremultiplied, blend, a, b, c, d, t.u0, t.v0, t.u1, t.v1, color);
}

// explicit-UV textured quad — ScaleGrid 9-slice cells carry their own UV sub-rect.
export function imageQuadUV(
	view: uint32, premultiplied: boolean, u0: float32, v0: float32, u1: float32, v1: float32,
	a: Vec2, b: Vec2, c: Vec2, d: Vec2, color: Color, blend: BlendMode,
): void {
	quad4(view, premultiplied, blend, a, b, c, d, u0, v0, u1, v1, color);
}
