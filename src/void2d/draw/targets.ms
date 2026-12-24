import { void2dWhiteView } from "../batcher";
import {
	BreakReason, NO_SHADER, samplerIndex, DrawContext2D, currentContext, targetDepth,
	renderTargetScaleNow, beginTargetList, endTargetList, recordBlur, SAVED_RUN_FLOATS,
} from "../displayList";
import { Color } from "../types";
import { PixelFormat } from "../../gpu/door";
import { BlendMode } from "../../gpu/state";
import { RenderTarget } from "../../gpu/target";
import { closeRun, openRun, projecting } from "./run";
import { clearEffect, restoreEffect } from "./effects";

export function currentRenderScale(): float32 {
	const ctx: DrawContext2D = currentContext();
	const targetScale: float32 = renderTargetScaleNow();
	return targetScale != 0.0 ? targetScale : ctx.frameDpi;
}

// Which pipeline set the following draws need: the offscreen one (single sample, no depth)
// or the swapchain one. Recorded per command rather than flipped here, because the replay
// runs after the recording has finished — the demo caught this the moment the display list
// landed, with every render-target draw replaying under the swapchain set.
// Open a render-target bracket. Nothing touches the GPU here: the commands that follow are
// moved into the hoisted target list when `endTarget` closes them, and the pass itself is
// opened by the replay, outside the swapchain pass. The emitter's run state is saved because
// the target has its own viewport and its own idea of what is already bound.
function stopOnTarget(target: RenderTarget, scale: float32): void {
	console.log(`void2d: beginTarget needs an allocated Rgba8 target and a positive scale, got ` +
		`${target.format.toString()} ${target.width}x${target.height} view ${target.attachment}` +
		` at scale ${scale}`);
	unreachable;
}

function stopOnEndWithoutTarget(): void {
	console.log("void2d: endTarget with no target open; every endTarget closes one beginTarget");
	unreachable;
}

function stopOnBlurOutsideTarget(): void {
	console.log("void2d: blurPass outside beginTarget; the blur draws only into a target");
	unreachable;
}

export function beginTarget(
	target: RenderTarget,
	w: float32,
	h: float32,
	scale: float32,
	ox: float32,
	oy: float32,
	clear: Color,
): void {
	target.requireCurrent("beginTarget");
	if (target.format != PixelFormat.Rgba8 || target.attachment == 0 || scale <= 0.0) {
		stopOnTarget(target, scale);
	}
	const rt: uint32 = target.attachment;
	const ctx: DrawContext2D = currentContext();
	if (projecting(ctx)) {
		console.log("void2d: beginTarget inside setHomography; clearHomography first");
		unreachable;
	}
	ctx.targetsFlushed = false;
	closeRun();
	if (targetDepth() == (ctx.savedView.length as int32)) {
		ctx.savedView.push(0 as uint32);
		for (let k: int32 = 0; k < SAVED_RUN_FLOATS; k++) { ctx.savedRun.push(0.0 as float32); }
		for (let k: int32 = 0; k < 4; k++) { ctx.savedSize.push(0.0 as float32); }
	}
	const slot: int32 = targetDepth() * SAVED_RUN_FLOATS;
	ctx.savedView[targetDepth()] = ctx.curView;
	ctx.savedRun[slot] = (ctx.curBlend as int32) as float32;
	ctx.savedRun[slot + 1] = ctx.curSampler as float32;
	ctx.savedRun[slot + 2] = ctx.curEffect as float32;
	ctx.savedRun[slot + 3] = ctx.curShader as float32;
	ctx.savedRun[slot + 4] = ctx.curBlock as float32;
	ctx.savedSize[targetDepth() * 4] = ctx.fbW;
	ctx.savedSize[targetDepth() * 4 + 1] = ctx.fbH;
	ctx.savedSize[targetDepth() * 4 + 2] = ctx.originX;
	ctx.savedSize[targetDepth() * 4 + 3] = ctx.originY;
	beginTargetList(rt, w, h, scale, clear.r, clear.g, clear.b, clear.a);
	ctx.fbW = w;
	ctx.fbH = h;
	ctx.originX = ox;
	ctx.originY = oy;
	// A fresh pass has nothing bound, so the first draw in it must not be told it can skip a
	// bind it never made.
	ctx.curView = void2dWhiteView();
	ctx.curBlend = BlendMode.Alpha;
	ctx.curSampler = samplerIndex(ctx.sceneSmooth, false);
	clearEffect();
	ctx.curShader = NO_SHADER;
	ctx.curBlock = 0;
	openRun(BreakReason.Barrier);
}

export function endTarget(): void {
	const ctx: DrawContext2D = currentContext();
	closeRun();
	const depth: int32 = targetDepth();
	if (!endTargetList()) { stopOnEndWithoutTarget(); }
	const slot: int32 = (depth - 1) * SAVED_RUN_FLOATS;
	ctx.curView = ctx.savedView[depth - 1];
	ctx.curBlend = (ctx.savedRun[slot] as int32) as BlendMode;
	ctx.curSampler = ctx.savedRun[slot + 1] as int32;
	restoreEffect(ctx.savedRun[slot + 2] as int32);
	ctx.curShader = ctx.savedRun[slot + 3] as int32;
	ctx.curBlock = ctx.savedRun[slot + 4] as int32;
	ctx.fbW = ctx.savedSize[(depth - 1) * 4];
	ctx.fbH = ctx.savedSize[(depth - 1) * 4 + 1];
	ctx.originX = ctx.savedSize[(depth - 1) * 4 + 2];
	ctx.originY = ctx.savedSize[(depth - 1) * 4 + 3];
	openRun(BreakReason.Barrier);
}

// One separable-blur tap pass (h2d.filter.Blur) recorded into the stream. `step` is the
// per-tap UV offset; run horizontal (step,0) then vertical (0,step) ping-ponging two RTs.
export function blurPass(srcView: uint32, stepX: float32, stepY: float32): void {
	if (targetDepth() == 0) { stopOnBlurOutsideTarget(); }
	closeRun();
	recordBlur(srcView, stepX, stepY);
	openRun(BreakReason.Barrier);
}
