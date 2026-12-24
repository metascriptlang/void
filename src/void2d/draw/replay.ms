import {
	void2dSetDpiScale, void2dReplay, void2dReplayTargets, void2dReplayList,
	void2dFailPendingTargets, void2dRememberContext, void2dActivateContext,
} from "../batcher";
import {
	CommandKind, COMMAND_FLOATS, CMD_KIND, CMD_PIPELINE, DrawContext2D, currentContext, useContext,
	isDefaultContext, uploaded, spriteInstanceCount, uiInstanceCount, commandCount,
	targetCommandCount, effectCount, vertexCount, pointCount, resolveScopes, wantPipelineSlot,
	wantJoinedSprites, commandPipelineSlot,
} from "../displayList";
import { Color } from "../types";
import {
	PassState, PixelFormat, passState, frameIndex, endPass, imageAlive, viewAlive,
	beginScreenPassWith,
} from "../../gpu/door";
import { doorBeginColorPass, doorBlankScreenPass } from "../../gpu/doorGpu.ms";
import { OpeningFill, openingFill } from "../openingFill";
import { RenderTarget } from "../../gpu/target";
import { fbWidth, fbHeight } from "../../host/gpu";
import { resolvePipelines } from "./pipelines";
import { finishRecording } from "./run";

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
