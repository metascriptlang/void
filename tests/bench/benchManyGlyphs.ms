// Void's counterpart of Bevy's many_glyphs UI-text arm (row T3, run with `--no-text2d`): one block of
// 100 000 digits ("0123456789" x 10 000), 4 px, wrapped at 1000 px, left-aligned, white, its box centred
// horizontally in an 1800x1080 window at scale 1 and top-aligned (Bevy's UI node row).
// BENCH_FONT is Bevy's default face, crates/bevy_text/src/FiraMono-subset.ttf, loaded through addFont;
// unset, void's own Inter draws. BENCH_RECOMPUTE=1 is `--recompute-text`: each frame the block is
// reshaped and rewrapped, by dropping the shape cache and nudging the wrap width between 1000 and
// 1000.25 (the text and its lines stay the same). BENCH_SECONDS (30), BENCH_SAMPLES (1).

import { env, exit } from "std/process";
import { gfxSetup } from "../../src/host/gpu";
import { BlendMode } from "../../src/gpu/state";
import { setup2d, preparePipelines } from "../../src/void2d/draw";
import { NodeRef, Scene2D } from "../../src/void2d/node";
import { create, present, tick } from "../../src/void2d/scene";
import { rgba } from "../../src/void2d/types";
import { addFont, DEFAULT_FONT, FontId } from "../../src/void2d/font";
import { clearShapeCache } from "../../src/void2d/textLayout";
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

// 1800 for the window driver on m1m, as benchUiGrid.ms: the Bevy side is patched to the same size.
const WIDTH: int32 = 1800;
const HEIGHT: int32 = 1080;
const WRAP: float32 = 1000.0;
const FONT_SIZE: float32 = 4.0;
const DT: float32 = (1.0 / 60.0) as float32;

let scene: Scene2D | null = null;
let block: NodeRef | null = null;
let recompute: boolean = false;
let frames: int32 = 0;
let seconds: float64 = 30.0;
let started: float64 = 0.0;

function init(): void {
	gfxSetup();
	setup2d();
	preparePipelines([BlendMode.Alpha]);
	let font: FontId = DEFAULT_FONT;
	const path: string = env.get("BENCH_FONT");
	if (path != "") {
		const loaded = addFont(path);
		if (!loaded.ok) {
			console.log(`bench: cannot load ${path}`);
			exit(1);
		}
		font = loaded.value;
	}
	recompute = env.get("BENCH_RECOMPUTE") == "1";
	seconds = (positiveEnv("BENCH_SECONDS", 30) as float64) * 1000.0;
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const digits: string = "0123456789".repeat(10000);
	const label = s.label(digits, FONT_SIZE, rgba(1.0, 1.0, 1.0, 1.0))
		.at(((WIDTH as float32) - WRAP) * 0.5, 0.0)
		.setFont(font)
		.setMaxWidth(WRAP);
	s.add(label);
	block = label;
	scene = s;
	console.log(`bench: ${digits.length} glyphs, recompute ${recompute ? 1 : 0}, font ${path}`);
	started = performance.now();
}

function frame(): void {
	if (scene === null || block === null) { return; }
	frames = frames + 1;
	if (recompute) {
		clearShapeCache();
		block.setMaxWidth(frames % 2 == 0 ? WRAP : WRAP + 0.25);
	}
	scene.tick(DT);
	scene.present();
	if (performance.now() - started >= seconds) { exit(0); }
}

setPresentMode(PresentMode.AutoNoVsync);
voidRunConfigured(WIDTH, HEIGHT, positiveEnv("BENCH_SAMPLES", 1), 0, init, frame);
