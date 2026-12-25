import {
	BreakReason, SOURCE_PREMULTIPLIED, DrawContext2D, currentContext, spriteInstanceCount,
	uiInstanceCount, recordUiDraw, commandCount, vertexCount, recordProjectiveDraw, Pipeline,
	restateClip, scissorFormsDiffer, recordSpriteDraw,
} from "../displayList";
import { BlendMode } from "../../gpu/state";
import { stop } from "../stop";
import { ImageViewId } from "../../gpu/handles";

// Close the open run as one Draw command. Called when the state changes, when a clip moves,
// and at the end of the bracket — never in the middle of a primitive.
export function closeRun(): void {
	const ctx: DrawContext2D = currentContext();
	if (!ctx.runOpen) { return; }
	match (ctx.curPipeline) {
		Pipeline.Sprite => {
			const instances: int32 = spriteInstanceCount() - ctx.runStart;
			if (instances > 0 && projecting(ctx)) { stopOnProjectedInstances("sprite"); }
			if (instances > 0) {
				recordSpriteDraw(
					ctx.runReason, ctx.runStart, instances, ctx.curView, ctx.curBlend,
					ctx.curSampler,
				);
			}
		},
		Pipeline.Ui => {
			const instances: int32 = uiInstanceCount() - ctx.runStart;
			if (instances > 0 && projecting(ctx)) { stopOnProjectedInstances("UI"); }
			if (instances > 0) {
				recordUiDraw(
					ctx.runReason, ctx.runStart, instances, ctx.curView, ctx.curBlend,
					ctx.curSampler, ctx.curEffect,
				);
			}
		},
		Pipeline.Vertex => {
			const count: int32 = vertexCount() - ctx.runStart;
			if (count > 0) {
				recordProjectiveDraw(
					ctx.runReason, ctx.runStart, count, ctx.curView, ctx.curBlend, ctx.curSampler,
					ctx.curEffect, ctx.curHomography,
				);
			}
		},
	}
	ctx.runOpen = false;
}

// Close the open run so the streams are final. Naming the step separates *recording is
// finished* from *the GPU is told about it*: `flushTargets` and `end2d` both start with it,
// and T1 uses it on its own, because a display list is assertable with no GPU at all and the
// replay is the one part that is not.
export function finishRecording(): void {
	closeRun();
}

export function openRun(reason: BreakReason): void {
	const ctx: DrawContext2D = currentContext();
	ctx.runStart = match (ctx.curPipeline) {
		Pipeline.Sprite => spriteInstanceCount(),
		Pipeline.Ui => uiInstanceCount(),
		Pipeline.Vertex => vertexCount(),
	};
	ctx.runReason = reason;
	ctx.runOpen = true;
}

export function useRun(
	pipeline: Pipeline, view: ImageViewId, premultiplied: boolean, blend: BlendMode,
): void {
	const ctx: DrawContext2D = currentContext();
	const sampler: int32 = (ctx.curSampler % SOURCE_PREMULTIPLIED) +
		(premultiplied ? SOURCE_PREMULTIPLIED : 0);
	if (ctx.runOpen && view == ctx.curView && sampler == ctx.curSampler && blend == ctx.curBlend
		&& ctx.curPipeline == pipeline) { return; }
	const reason: BreakReason = !ctx.runOpen ? BreakReason.First
		: (ctx.curPipeline != pipeline ? BreakReason.Pipeline
		: (view != ctx.curView ? BreakReason.View
		: (blend != ctx.curBlend ? BreakReason.Blend : BreakReason.Sampler)));
	const before: int32 = commandCount();
	const from: Pipeline = ctx.curPipeline;
	closeRun();
	ctx.curView = view;
	ctx.curSampler = sampler;
	ctx.curBlend = blend;
	ctx.curPipeline = pipeline;
	// With no draw recorded for the run just closed, the replay keeps the scissor that run's
	// pipeline wanted, and a draw of the same pipeline id as the last one does not re-apply.
	if (from != pipeline && commandCount() == before && scissorFormsDiffer(from, pipeline)) {
		restateClip();
	}
	openRun(reason);
}

function runCursor(): int32 {
	const ctx: DrawContext2D = currentContext();
	return match (ctx.curPipeline) {
		Pipeline.Sprite => spriteInstanceCount(),
		Pipeline.Ui => uiInstanceCount(),
		Pipeline.Vertex => vertexCount(),
	};
}

export function splitRun(): boolean {
	const ctx: DrawContext2D = currentContext();
	if (!ctx.runOpen || runCursor() == ctx.runStart) { return false; }
	const reason: BreakReason = ctx.runReason;
	closeRun();
	openRun(reason);
	return true;
}

export function closeLaneRun(): boolean {
	const ctx: DrawContext2D = currentContext();
	ctx.laneRunWasOpen = ctx.runOpen;
	const before: int32 = commandCount();
	closeRun();
	return commandCount() > before;
}

export function restoreLaneRun(): void {
	const ctx: DrawContext2D = currentContext();
	ctx.runOpen = ctx.laneRunWasOpen;
}

export function projecting(ctx: DrawContext2D): boolean {
	return ctx.curHomography.g != 0.0 || ctx.curHomography.h != 0.0;
}

function stopOnProjectedInstances(what: string): void {
	stop(`a ${what} instance drawn inside setHomography; only vertex quads ` +
		"(imageQuad, drawImage, drawRect) draw through a homography");
}
