import {
	void2dSetup, void2dWhiteView, void2dSetDpiScale, void2dFrameBegin, void2dSetTextGamma,
	void2dFrameEnd, void2dFrameSerial,
} from "../batcher";
import { setCommitHook } from "../../gpu/frameCommit";
import { beginGlyphFrame, setSdfRegime } from "../labelText";
import { gammaRatios, DEFAULT_TEXT_GAMMA, DEFAULT_TEXT_CONTRAST } from "../textGamma";
import {
	BreakReason, NO_SHADER, samplerIndex, DrawContext2D, currentContext, useDefaultContext,
	resetContext, Pipeline,
} from "../displayList";
when (voidProfiler) {
	import { profilerSetup, profilerCollect, profilerFrameOpened } from "../frameMarks";
}
import { BlendMode } from "../../gpu/state";
import { clearEffect } from "./effects";
import { stop } from "../stop";

export function setTextGamma(gamma: float32, contrast: float32): void {
	const r = gammaRatios(gamma);
	void2dSetTextGamma(r.r0, r.r1, r.r2, r.r3, contrast);
}

// `setup2d` registers this as the bridge's commit hook, so `commit()` already runs it and no
// frame has to call it. Exported so a test can close a frame it never committed.
export function frameEnd(): void { void2dFrameEnd(); }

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

function requireConsumed(ctx: DrawContext2D, act: string): void {
	if (!ctx.prepared) { return; }
	stop(`${act} context ${ctx.id} before drawScreen consumed its prepared frame`);
}

export function openBracket(w: float32, h: float32, dpi: float32): void {
	const ctx: DrawContext2D = currentContext();
	requireConsumed(ctx, "record");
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
	requireConsumed(ctx, "reset");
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
