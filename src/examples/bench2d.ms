// void2d frame budget (docs/TESTING.md "T4"): a UI scene of 10 000 cards, each a Rect with
// a Label child — box/text alternation in tree order — and a sprite-only scene of the same
// size. tests/bench/bench{Ui,Sprites}.ms are the entries; each prints one machine-readable
// row per metric and exits, and tests/bench/baseline.json is what those rows are gated on.
//
// What gates and what only reports (docs/TESTING.md "T4"): counters are deterministic for a
// given build and fail the gate; milliseconds are reported with a warn threshold and never
// fail a commit, because this is a shared developer box.

import { gfxSetup } from "../host/gpu";
import { BlendMode } from "../gpu/state";
import { setup2d, preparePipelines, uploadBytes } from "../void2d/draw";
import { pageCount } from "../void2d/glyphAtlas";
import { glyphAtlas } from "../void2d/labelText";
import { NodeRef, Scene2D } from "../void2d/node";
import { present, tick } from "../void2d/scene";
import { rgba } from "../void2d/types";
import { benchExit, benchFrameWorkMs, benchProcessCpuMs, benchThreadCpuMs } from "./benchClock";
import { show } from "./bench2d/editor";
import { RasterCounts, Readings, rasterCounts, report } from "./bench2d/report";
import { Bench, BenchKind, SWEEP_FRAMES, benchFor } from "./bench2d/scenes";

export { BenchKind } from "./bench2d/scenes";

const MEASURED_FRAMES: int32 = 120;
const FRAME_DT: float32 = 1.0 / 60.0;
const SWEEP_SPAN: float32 = (SWEEP_FRAMES - 1) as float32;
const SWEEP_MIN: float32 = 0.5;
const SWEEP_MAX: float32 = 4.0;
const SDF_SETTLE_ANGLE: float32 = 0.5;
const SCROLL_STEP: int32 = 37;
const SCROLL_SPAN: int32 = 2600;
const NO_COUNTS: RasterCounts = { coverage: 0, colour: 0, sdf: 0, outline: 0 };

let bench: Bench | null = null;
let frameIndex: int32 = 0;
let readings: Readings = {
	atFirstPaint: NO_COUNTS,
	beforeMeasure: NO_COUNTS,
	firstPaintUploadBytes: 0,
	sweepPeakPages: 0,
	firstPaintMs: 0.0,
	presentMs: 0.0,
	frameWorkMs: 0.0,
	threadCpuStarted: 0.0,
	processCpuStarted: 0.0,
};

export function benchInit(kind: BenchKind): void {
	gfxSetup();
	setup2d();
	const prepared: Vec<BlendMode> = [BlendMode.Alpha];
	preparePipelines(prepared);
	bench = benchFor(kind, Scene2D.create(rgba(0.08, 0.09, 0.11, 1.0)));
}

// The zoom sweep runs inside the warm-up: the code block scales from 0.5 to 4 over the
// sweep frames and settles back at 1 before the measured frames begin, so the measured
// frames prove a steady state after the atlas has churned, not before. The SDF scene turns
// the block through a full circle in the sweep frames after the zoom, then holds it at
// SDF_SETTLE_ANGLE, because a block at identity draws in the coverage regime and would make the
// measured frames say nothing about the SDF cache.
function sweep(block: NodeRef, turns: boolean, step: int32): void {
	block.setScale(sweepScale(step));
	if (turns) { block.setRotation(sweepAngle(step)); }
}

function sweepScale(step: int32): float32 {
	if (step >= SWEEP_FRAMES) { return 1.0; }
	return SWEEP_MIN + (SWEEP_MAX - SWEEP_MIN) * (step as float32) / SWEEP_SPAN;
}

function sweepAngle(step: int32): float32 {
	if (step < SWEEP_FRAMES) { return 0.0; }
	if (step >= 2 * SWEEP_FRAMES) { return SDF_SETTLE_ANGLE; }
	return 2.0 * (Math.PI as float32) * ((step - SWEEP_FRAMES) as float32) / SWEEP_SPAN;
}

function paintFirst(run: Bench): void {
	const started = performance.now();
	run.scene.present();
	readings.firstPaintMs = performance.now() - started;
	readings.atFirstPaint = rasterCounts();
	readings.firstPaintUploadBytes = uploadBytes();
}

function warmUp(run: Bench): void {
	const swept = run.swept;
	if (swept !== null) { sweep(swept, run.turns, frameIndex - 2); }
	run.scene.present();
	readings.sweepPeakPages = Math.max(readings.sweepPeakPages, glyphAtlas.pageCount());
	readings.beforeMeasure = rasterCounts();
}

function measure(run: Bench): void {
	run.scene.tick(FRAME_DT);
	const scrolled = run.scrolled;
	if (scrolled !== null) {
		scrolled.scrollTo(0.0, ((frameIndex * SCROLL_STEP) % SCROLL_SPAN) as float32);
	}
	const edit = run.edit;
	if (edit !== null) { edit.show(frameIndex % 2 == 0); }
	const started = performance.now();
	run.scene.present();
	readings.presentMs += performance.now() - started;
}

export function benchFrame(): void {
	const run = bench;
	if (run === null) { return; }
	frameIndex++;
	const measured = frameIndex - run.warmupFrames;
	if (measured > 1) { readings.frameWorkMs += benchFrameWorkMs(); }
	if (measured == MEASURED_FRAMES + 1) {
		report(run, readings, MEASURED_FRAMES);
		benchExit(0);
	}
	if (measured == 1) {
		readings.threadCpuStarted = benchThreadCpuMs();
		readings.processCpuStarted = benchProcessCpuMs();
	}
	if (frameIndex == 1) {
		paintFirst(run);
	} else if (measured <= 0) {
		warmUp(run);
	} else {
		measure(run);
	}
}
