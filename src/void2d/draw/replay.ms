import {
	void2dSetDpiScale, void2dReplay, void2dReplayTargets, void2dReplayList,
	void2dFailPendingTargets, listAt, void2dRememberContext, void2dActivateContext,
} from "../batcher";
import {
	CommandKind, DrawCommand, DrawContext2D, currentContext, useContext,
	isDefaultContext, uploaded, spriteInstanceCount, uiInstanceCount, commandCount,
	targetCommandCount, effectCount, vertexCount, pointCount, resolveScopes, wantPipelineSlot,
	wantJoinedSprites, commandPipelineSlot, Program2D, COVERED_SCREEN, DEEP_SCREEN,
	pipelineSlot,
} from "../displayList";
import { Color } from "../types";
import {
	PassState, PixelFormat, passState, frameIndex, endPass, imageAlive, viewAlive,
	beginScreenPassWith,
} from "../../gpu/door";
import { doorBeginColorPass, doorBlankScreenPass } from "../../gpu/doorGpu.ms";
import { FrameSize, OpeningFill, openingFill } from "../openingFill";
import { coveringBoxes } from "../coveringBoxes";
import { RenderTarget } from "../../gpu/target";
import { fbWidth, fbHeight } from "../../host/gpu";
import { BlendMode } from "../../gpu/state";
import { resolvePipelines } from "./pipelines";
import { finishRecording } from "./run";
import { stop } from "../stop";
import { NO_IMAGE, NO_VIEW } from "../../gpu/handles";

// Upload the frame and run every render-target pass. Called with NO pass open, before the
// swapchain pass is begun: that ordering is the phase's whole point, because a target pass
// opened inside the swapchain pass is what sokol asserts on.
export function flushTargets(): void {
	const ctx: DrawContext2D = currentContext();
	finishRecording();
	resolveScopes();
	const targets: int32 = ctx.targetsPending ? targetCommandCount() : 0;
	wantJoinedSprites(ctx.commands, commandCount(), -1);
	wantJoinedSprites(ctx.targetCommands, targets, -1);
	resolvePipelines();
	void2dSetDpiScale(ctx.frameDpi);
	ctx.targetsPending = false;
	if (isDefaultContext(ctx)) {
		ctx.frameLive = void2dReplayTargets(
			ctx.commands, commandCount(), ctx.targetCommands, targets,
			ctx.effects, effectCount(), ctx.blocks,
			ctx.scopeValues, ctx.scopeTotal,
			ctx.points, pointCount(), ctx.indices, vertexCount(),
			ctx.spriteInstances, spriteInstanceCount(),
			ctx.uiInstances, uiInstanceCount(),
		);
	} else {
		ctx.frameLive = void2dReplayList(
			ctx.id, ctx.commands, commandCount(), ctx.targetCommands, targets,
			ctx.effects, effectCount(), ctx.blocks,
			ctx.scopeValues, ctx.scopeTotal,
			ctx.points, pointCount(), ctx.indices, vertexCount(),
			ctx.uploadAll || ctx.dirtyVertices,
			ctx.spriteInstances, spriteInstanceCount(), ctx.uploadAll || ctx.dirtySprites,
			ctx.uiInstances, uiInstanceCount(),
			ctx.dirtyUi, ctx.uploadAll ? -1 : ctx.dirtyUiTotal, ctx.skipsHidden,
		);
	}
	void2dRememberContext(ctx.id, ctx.frameLive);
	uploaded();
	ctx.targetsFlushed = true;
}

function requirePrepared(ctx: DrawContext2D, call: string): void {
	if (ctx.prepared) { return; }
	stop(`${call} context ${ctx.id} with no prepared frame`);
}

function requireNoPass(ctx: DrawContext2D, call: string): void {
	if (passState() == PassState.None) { return; }
	stop(`${call} context ${ctx.id} with a pass already open`);
}

function requireThisFrame(ctx: DrawContext2D, call: string): void {
	if (ctx.preparedFrame == frameIndex()) { return; }
	stop(`${call} context ${ctx.id} after its prepared frame expired`);
}

function requirePreparedSize(ctx: DrawContext2D, call: string, w: int32, h: int32): void {
	if (!(ctx.frameDpi > 0.0) || !Number.isFinite(ctx.frameDpi) ||
		ctx.fbW != (w as float32) / ctx.frameDpi || ctx.fbH != (h as float32) / ctx.frameDpi) {
		stop(`${call} ${w}x${h} does not match prepared ` +
			`${ctx.fbW}x${ctx.fbH} at DPI ${ctx.frameDpi}`);
	}
}

export function prepare(this ctx: DrawContext2D): void {
	if (ctx.prepared) { stop(`prepare context ${ctx.id} again before drawScreen`); }
	requireNoPass(ctx, "prepare");
	useContext(ctx);
	flushTargets();
	ctx.screenCursor = 0;
	ctx.openingPass = 0;
	ctx.prepared = true;
	ctx.preparedFrame = frameIndex();
}

const CLEAR_APART_SPRITES: int32 = 8192;

// Keep the clear in the screen's own pass below this many sprites. On an Apple GPU a crowd of them that
// overlap costs 4 to 10% less in a pass that loads, and every frame 0.01 to 0.03 ms for the pass more
// (m1m, 2026-12-25).
export function clearsApart(sprites: int32): boolean {
	when ((macos || ios) && !voidDummy && !voidCpu && !voidGlCore && !voidVulkan) {
		return sprites >= CLEAR_APART_SPRITES;
	} else {
		return false;
	}
}

function chooseCovers(ctx: DrawContext2D, folds: boolean, size: FrameSize, opening: int32): void {
	ctx.covers.length = 0;
	if (!ctx.skipsHidden || !folds || !ctx.frameLive) { return; }
	coveringBoxes(
		ctx.covers, listAt(ctx.id).boxes, ctx.commands, ctx.commandTotal, ctx.scopeValues,
		ctx.scopeTotal, ctx.uiInstances, size, opening,
	);
	if (ctx.covers.length == 0) { return; }
	wantPipelineSlot(
		pipelineSlot(Program2D.BoxInside as int32, DEEP_SCREEN, BlendMode.None as int32),
	);
	wantPipelines(ctx, COVERED_SCREEN);
}

// Opens the screen pass over the prepared list, cleared to the colour its opening boxes would
// cover it with; the first replay leaves them out if nothing else has drawn in the pass by then.
export function beginScreen(this ctx: DrawContext2D, clear: Color, folds: boolean): void {
	requirePrepared(ctx, "beginScreen");
	const size: FrameSize = { width: fbWidth(), height: fbHeight(), dpi: ctx.frameDpi };
	const fill: OpeningFill = openingFill(
		ctx.commands, folds ? ctx.commandTotal : 0, ctx.scopeValues, ctx.scopeTotal,
		ctx.uiInstances, size, clear,
	);
	chooseCovers(ctx, folds, size, fill.instances);
	beginScreenPassWith(
		fill.color.r, fill.color.g, fill.color.b, fill.color.a, clearsApart(ctx.spriteInstanceTotal),
	);
	ctx.openingInstances = fill.instances;
	ctx.openingPass = doorBlankScreenPass();
}

function requireScreenDraw(ctx: DrawContext2D, call: string): void {
	requirePrepared(ctx, call);
	if (passState() != PassState.Screen) {
		stop(`${call} context ${ctx.id} outside a screen pass`);
	}
	requireThisFrame(ctx, call);
	requirePreparedSize(ctx, call, fbWidth(), fbHeight());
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
		stop(`drawScreenUntil context ${ctx.id} at command ${boundary}, ` +
			`outside ${ctx.screenCursor}..${ctx.commandTotal}`);
	}
	useContext(ctx);
	replayScreen(ctx, ctx.screenCursor, boundary);
	ctx.screenCursor = boundary;
}

function requireTargetDraw(ctx: DrawContext2D, target: RenderTarget): void {
	requirePrepared(ctx, "drawTarget");
	requireNoPass(ctx, "drawTarget");
	requireThisFrame(ctx, "drawTarget");
	if (ctx.screenCursor > 0) { stop(`drawTarget context ${ctx.id} after drawScreenUntil`); }
	target.requireCurrent("drawTarget");
	if (target.format != PixelFormat.Rgba8 || target.width <= 0 || target.height <= 0 ||
		target.image == NO_IMAGE || target.attachment == NO_VIEW) {
		stop("drawTarget needs an allocated Rgba8 target with a positive pixel size");
	}
	if (!imageAlive(target.image) || !viewAlive(target.attachment)) {
		stop("drawTarget on a render target that was released");
	}
	requirePreparedSize(ctx, "drawTarget", target.width, target.height);
}

// Makes the pipelines every run of the prepared list needs on `target`.
function wantPipelines(ctx: DrawContext2D, target: int32): void {
	for (let i: int32 = 0; i < ctx.commandTotal; i++) {
		const cmd: DrawCommand = ctx.commands[i];
		if (cmd.kind != CommandKind.Draw) { continue; }
		wantPipelineSlot(commandPipelineSlot(cmd.pipeline as int32, cmd, target));
	}
	wantJoinedSprites(ctx.commands, ctx.commandTotal, target);
	resolvePipelines();
}

export function drawTarget(this ctx: DrawContext2D, target: RenderTarget, clear: Color): void {
	requireTargetDraw(ctx, target);
	wantPipelines(ctx, 1);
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
		l.commands[from..to], to - from, from,
		l.effects, effectCount(), l.blocks,
		l.scopeValues, l.scopeTotal,
		l.points, l.indices, l.spriteInstances, l.uiInstances,
		l.fbW, l.fbH, covered ? l.openingInstances : 0,
		covered && to == l.commandTotal ? l.covers : [],
	);
}
