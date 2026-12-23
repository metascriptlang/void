// The rows a finished bench prints, one `key value` pair a line.

import { benchFrameWorkMs, benchProcessCpuMs, benchThreadCpuMs } from "../benchClock";
import { DEFAULT_FONT } from "../../void2d/font";
import {
	drawCallCount,
	buffersAlive,
	uploadCount,
	uploadBytes,
	atlasImagesAlive,
	recordedVertexCount,
	recordedUiInstanceCount,
	recordedSpriteInstanceCount,
	droppedFrames,
} from "../../void2d/draw";
import { renderTargetsAlive } from "../../void2d/render";
import { glyphAtlas, glyphRasterizations } from "../../void2d/labelText";
import { PageKind } from "../../void2d/glyphAtlas";
import { getChildAt } from "../../void2d/node";
import { isDirty } from "../../void2d/scene";
import { Align, calcTextWidth, describe } from "../../void2d/textLayout";
import { glyphLookups } from "../../void2d/face";
import { CODE_LINE } from "./codeBlock";
import { Bench } from "./scenes";
when (voidProfiler) {
	import { frameStats, profilerCollect } from "../../void2d/frameMarks";
	import { ringCount, ringPercentile } from "../../void2d/profiler";
}
when (voidSdfText) {
	import { void2dGlyphSdfGenerations } from "../../void2d/glyph";
}

export struct RasterCounts {
	coverage: int32;
	colour: int32;
	sdf: int32;
	outline: int32;
}

export struct Readings {
	atFirstPaint: RasterCounts;
	beforeMeasure: RasterCounts;
	firstPaintUploadBytes: int32;
	sweepPeakPages: int32;
	firstPaintMs: float64;
	presentMs: float64;
	frameWorkMs: float64;
	threadCpuStarted: float64;
	processCpuStarted: float64;
}

export function rasterCounts(): RasterCounts {
	return {
		coverage: glyphRasterizations(),
		colour: glyphAtlas.colourRasterizations,
		sdf: sdfGenerations(),
		outline: glyphAtlas.outlineRasterizations,
	};
}

function sdfGenerations(): int32 {
	when (voidSdfText) {
		return void2dGlyphSdfGenerations() as int32;
	} else {
		return 0;
	}
}

function since(this now: RasterCounts, then: RasterCounts): RasterCounts {
	return {
		coverage: now.coverage - then.coverage,
		colour: now.colour - then.colour,
		sdf: now.sdf - then.sdf,
		outline: now.outline - then.outline,
	};
}

function row<T>(this bench: Bench, key: string, value: T): void {
	console.log(`${bench.name}.${key} ${value}`);
}

// The two instance streams are here because P2's acceptance criterion A2 asks for it, and
// what it asks for is a SHAPE, not a number: draws falling while instances hold at the node
// count is the only reading that means "batched". Instances falling with draws means nodes
// were dropped, and `draws` alone cannot tell those apart.
//
// Both streams, per scene, rather than one number: that makes B5 gated rather than argued -
// `sprites.uiInstances` is 0, so a sprite-only frame provably emits nothing into the UI
// pipeline, which a per-mode count could never say because an empty frame reads zero of
// every mode too.
//
// `retainedNodes` is how many nodes carry a mesh of their own — the Labels. Since P1 they
// all draw: `buffersAlive` is constant in the node count, because the whole frame shares one
// growing vertex buffer instead of one per node, and `vertices` is what proves every label
// emitted its geometry rather than being silently dropped by a full resource pool.
export function report(bench: Bench, readings: Readings, frames: int32): void {
	const steady = rasterCounts().since(readings.beforeMeasure);
	const swept = readings.beforeMeasure.since(readings.atFirstPaint);
	bench.row("nodes", bench.nodes);
	bench.row("retainedNodes", bench.retained);
	bench.row("draws", drawCallCount());
	bench.row("buffersAlive", buffersAlive());
	bench.row("vertices", recordedVertexCount());
	bench.row("uiInstances", recordedUiInstanceCount());
	bench.row("spriteInstances", recordedSpriteInstanceCount());
	bench.row("uploads", uploadCount());
	bench.row("uploadBytes", uploadBytes());
	bench.row("atlasImages", atlasImagesAlive());
	bench.row("renderTargets", renderTargetsAlive());
	bench.row("droppedFrames", droppedFrames());
	bench.row("glyphRasterizationsSteady", steady.coverage);
	bench.row("glyphPages", glyphAtlas.pagesOfKind(PageKind.Coverage));
	bench.row("glyphBytes", glyphAtlas.bytesOfKind(PageKind.Coverage));
	bench.row("colourPages", glyphAtlas.pagesOfKind(PageKind.Rgba));
	bench.row("colourBytes", glyphAtlas.bytesOfKind(PageKind.Rgba));
	bench.row("colourRasterizationsSteady", steady.colour);
	bench.row("sweepColourRasterizations", swept.colour);
	bench.row("sdfPages", glyphAtlas.pagesOfKind(PageKind.Sdf));
	bench.row("sdfBytes", glyphAtlas.bytesOfKind(PageKind.Sdf));
	bench.row("sdfGenerationsSteady", steady.sdf);
	bench.row("sweepSdfGenerations", swept.sdf);
	bench.row("outlineRasterizationsSteady", steady.outline);
	bench.row("sweepOutlineRasterizations", swept.outline);
	bench.row("firstPaintRasterizations", readings.atFirstPaint.coverage);
	bench.row("firstPaintUploadBytes", readings.firstPaintUploadBytes);
	bench.row("idleDirty", bench.scene.isDirty() ? 1 : 0);
	bench.row("sweepPeakPages", readings.sweepPeakPages);
	bench.row("sweepRasterizations", swept.coverage);
	bench.row("firstPaint.ms", readings.firstPaintMs);
	bench.row("present.ms", readings.presentMs / (frames as float64));
	reportFrameCost(bench, readings, frames as float64);
	reportProfile(bench);
	reportFirstLine(bench);
}

function reportFrameCost(bench: Bench, readings: Readings, frames: float64): void {
	if (benchFrameWorkMs() >= 0.0) { bench.row("frameWork.ms", readings.frameWorkMs / frames); }
	const threadCpu = benchThreadCpuMs();
	if (threadCpu >= 0.0) {
		bench.row("frameThreadCpu.ms", (threadCpu - readings.threadCpuStarted) / frames);
	}
	const processCpu = benchProcessCpuMs();
	if (processCpu >= 0.0) {
		bench.row("frameProcessCpu.ms", (processCpu - readings.processCpuStarted) / frames);
	}
}

function milliseconds(ns: int64): float64 { return (ns as float64) / 1000000.0; }

function reportProfile(bench: Bench): void {
	when (voidProfiler) {
		profilerCollect();
		const stats = frameStats;
		bench.row("profileFrames", stats.frames);
		if (stats.draws.ringCount() == 0) { return; }
		const draw = stats.draws;
		bench.row("profileDrawP50.ms", milliseconds(draw.ringPercentile(50)));
		bench.row("profileDrawP99.ms", milliseconds(draw.ringPercentile(99)));
		bench.row("profileDrawMax.ms", milliseconds(draw.ringPercentile(100)));
		if (stats.dirtyToPresent.ringCount() == 0) { return; }
		const dirty = stats.dirtyToPresent;
		bench.row("profileDirtyP50.ms", milliseconds(dirty.ringPercentile(50)));
		bench.row("profileDirtyMax.ms", milliseconds(dirty.ringPercentile(100)));
	}
}

function reportFirstLine(bench: Bench): void {
	const swept = bench.swept;
	if (swept === null) { return; }
	bench.row("measureGlyphLookups", measureGlyphLookups());
	const first = swept.getChildAt(0);
	bench.row("lineWidth", first.textWidth());
	bench.row("lineHeight", first.textHeight());
}

// What one measure call costs once the faces are loaded and the fallback cache is warm: the
// Neon host's Yoga measure callback makes this call per text node per layout pass.
function measureGlyphLookups(): int32 {
	const before = glyphLookups();
	const measured = calcTextWidth(CODE_LINE, {
		font: DEFAULT_FONT,
		size: 13.0,
		letterSpacing: 0.0,
		lineSpacing: 0.0,
		maxWidth: 0.0,
		align: Align.Left,
	});
	if (!measured.ok) {
		console.log(`bench2d: the code line was refused: ${measured.error.describe()}`);
		unreachable;
	}
	return (glyphLookups() - before) as int32;
}
