// Void's counterpart of Bevy's text_pipeline (row T3): one centred block of 98 spans, "text" x i in blue
// then "pipeline" x i in yellow for i = 1..49 (14 700 glyphs), whose wrap width is (1 + sin t) * 600 px
// and changes every frame, in an 1800x1080 window at scale 1. Bevy draws the spans in FiraMono-Medium
// (4 + i % 10 px) and FiraSans-Bold (4 + i % 11 px); a void label has one size, so the block is
// 8.8 px (the glyph-weighted mean of those sizes), and BENCH_MONO / BENCH_BOLD are the two
// face files (Bevy's assets/fonts), loaded through addFont; unset, void's own Inter draws both.
// The width is clamped to 1 px: void reads 0 as unbounded. BENCH_SECONDS (30), BENCH_SAMPLES (1).

import { env, exit } from "std/process";
import { gfxSetup } from "../../src/host/gpu";
import { BlendMode } from "../../src/gpu/state";
import { setup2d, preparePipelines } from "../../src/void2d/draw";
import { NodeRef, Scene2D } from "../../src/void2d/node";
import { create, present, tick } from "../../src/void2d/scene";
import { Color, rgba } from "../../src/void2d/types";
import { addFont, DEFAULT_FONT, FontId } from "../../src/void2d/font";
import { Align, TextRun } from "../../src/void2d/textLayout";
import { PresentMode, setPresentMode } from "../../src/host/window";
import { positiveEnv } from "./frameTimeLog";

@include("../../src/host/bridge.h");

extern function voidRunConfigured(
	w: int32,
	h: int32,
	sampleCount: int32,
	highDpi: int32,
	init: () => void,
	frame: () => void,
): void;

const WIDTH: int32 = 1800;
const HEIGHT: int32 = 1080;
const DT: float32 = (1.0 / 60.0) as float32;

let scene: Scene2D | null = null;
let block: NodeRef | null = null;
let seconds: float64 = 30.0;
let started: float64 = 0.0;

function loadFace(name: string): FontId {
	const path: string = env.get(name);
	if (path == "") { return DEFAULT_FONT; }
	const loaded = addFont(path);
	if (!loaded.ok) {
		console.log(`bench: cannot load ${path}`);
		exit(1);
	}
	return loaded.value;
}

function run(len: int32, font: FontId, color: Color): TextRun {
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	return {
		len: len, font: font, color: color, background: clear, underline: clear,
		strikethrough: clear,
	};
}

function init(): void {
	gfxSetup();
	setup2d();
	preparePipelines([BlendMode.Alpha]);
	const mono: FontId = loadFace("BENCH_MONO");
	const bold: FontId = loadFace("BENCH_BOLD");
	seconds = (positiveEnv("BENCH_SECONDS", 30) as float64) * 1000.0;
	const blue: Color = rgba(0.0, 0.0, 1.0, 1.0);
	const yellow: Color = rgba(1.0, 1.0, 0.0, 1.0);
	let text: string = "";
	const runs: TextRun[] = [];
	for (let i: int32 = 1; i < 50; i++) {
		const first: string = "text".repeat(i);
		const second: string = "pipeline".repeat(i);
		text += first + second;
		runs.push(run(first.length as int32, mono, blue));
		runs.push(run(second.length as int32, bold, yellow));
	}
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const label = s.label(text, 8.8, blue).at(0.0, 20.0).setTextAlign(Align.Center).setMaxWidth(600.0);
	label.setTextRuns(runs);
	s.add(label);
	block = label;
	scene = s;
	console.log(`bench: ${text.length} glyphs in ${runs.length} spans`);
	started = performance.now();
}

function frame(): void {
	if (scene === null || block === null) { return; }
	const elapsed: float64 = (performance.now() - started) / 1000.0;
	let width: float32 = ((1.0 + Math.sin(elapsed)) * 600.0) as float32;
	if (width < 1.0) { width = 1.0; }
	block.at(((WIDTH as float32) - width) * 0.5, 20.0).setMaxWidth(width);
	scene.tick(DT);
	scene.present();
	if (elapsed * 1000.0 >= seconds) { exit(0); }
}

setPresentMode(PresentMode.AutoNoVsync);
voidRunConfigured(WIDTH, HEIGHT, positiveEnv("BENCH_SAMPLES", 1), 0, init, frame);
