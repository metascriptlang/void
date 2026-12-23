// Void's counterpart of Bevy's many_buttons `--no-borders --image-freq 0` (docs/VOID2D.md "Bevy
// baseline"): a 110x110 grid of flat coloured boxes, each with a 7 px two-colour label "column, row"
// (Bevy's two text spans), the box 90%/110 of the window wide and high with a 5% margin each side,
// the rainbow hsl(row % column / 110 * 360, 0.9, 0.8), centred in an 1800x1080 window at scale 1.
// BENCH_MODE=static leaves the scene alone after the first frame (Bevy's layout and text are
// unchanged, but its `set_text_colors_changed` marks every text colour changed each frame);
// BENCH_MODE=touch rewrites every label's colours each frame, alternating two values, which is that
// system's work. BENCH_SECONDS (30), BENCH_SAMPLES (1: the macOS window driver refuses more).
// BENCH_UI=default is Bevy's many_buttons with no flags (row U2): a border of VMin(0.05 * 90 / 110)
// of the window's smaller side on every box, each edge rounded to 0 or 1 px by position as taffy does, 0.5 alpha white, and the BENCH_IMAGE file (Bevy's
// assets/branding/icon.png) stretched over the box on every button whose column + row is a
// multiple of 4, under the label. Unset, the scene is the flat one above.

import { env, exit } from "std/process";
import { gfxSetup, makeImage, makeView } from "../../src/host/gpu";
import { Texture } from "../../src/gpu/texture";
import { loadImageFile } from "../../src/assets/imageFile";
import { BoxStyle, BorderWidths, CornerRadii } from "../../src/void2d/boxStyle";
import { BlendMode } from "../../src/gpu/state";
import { setup2d, preparePipelines } from "../../src/void2d/draw";
import { NodeRef, Scene2D } from "../../src/void2d/node";
import { add, create, present, tick } from "../../src/void2d/scene";
import { Color, rgba, tile } from "../../src/void2d/types";
import { TextRun } from "../../src/void2d/textLayout";
import { DEFAULT_FONT } from "../../src/void2d/font";
import { PresentMode, setPresentMode } from "../../src/host/window";
import { FrameTimeLog, positiveEnv, startFrameTimeLog, tick as logFrameTime } from "./frameTimeLog";

@include("../../src/host/bridge.h");

extern function voidRunConfigured(
	w: int32,
	h: int32,
	sampleCount: int32,
	highDpi: int32,
	init: () => void,
	frame: () => void,
): void;

// 1800, not Bevy's 1920: the macOS window driver on m1m clamps a 1920-wide window to 1800 (the
// drawable reads 1800x1080), and the Bevy side is patched to the same size.
const WIDTH: int32 = 1800;
const HEIGHT: int32 = 1080;
const BUTTONS: int32 = 110;
const FONT_SIZE: float32 = 7.0;
const DT: float32 = (1.0 / 60.0) as float32;

let scene: Scene2D | null = null;
let labels: Vec<NodeRef> = [];
let lengths: Vec<int32> = [];
let touch: boolean = false;
let frames: int32 = 0;
let frameLog: FrameTimeLog = startFrameTimeLog(1);

function channel(p: float32, q: float32, t0: float32): float32 {
	let t: float32 = t0;
	if (t < 0.0) { t = t + 1.0; }
	if (t > 1.0) { t = t - 1.0; }
	if (t < 1.0 / 6.0) { return p + (q - p) * 6.0 * t; }
	if (t < 0.5) { return q; }
	if (t < 2.0 / 3.0) { return p + (q - p) * (2.0 / 3.0 - t) * 6.0; }
	return p;
}

function hsl(hue: float32, s: float32, l: float32): Color {
	const q: float32 = l < 0.5 ? l * (1.0 + s) : l + s - l * s;
	const p: float32 = 2.0 * l - q;
	const h: float32 = hue / 360.0;
	return rgba(channel(p, q, h + 1.0 / 3.0), channel(p, q, h), channel(p, q, h - 1.0 / 3.0), 1.0);
}

function run(len: int32, color: Color): TextRun {
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	return {
		len: len, font: DEFAULT_FONT, color: color, background: clear, underline: clear,
		strikethrough: clear,
	};
}

function runs(columnLength: int32, rowLength: int32, first: Color, second: Color): TextRun[] {
	return [run(columnLength, first), run(rowLength, second)];
}

// Taffy's round_layout of an edge (taffy-0.7.7 src/compute/mod.rs:219), which Bevy runs on every border: each
// edge is 0 or 1 px by its cumulative position, and bevy_ui_render skips a node whose four edges are 0.
function snap(v: float32): float32 {
	return Math.floor((v + 0.5) as float64) as float32;
}

function init(): void {
	gfxSetup();
	setup2d();
	const prepared: Vec<BlendMode> = [BlendMode.Alpha];
	preparePipelines(prepared);
	const s = Scene2D.create(rgba(0.08, 0.09, 0.11, 1.0));
	touch = env.get("BENCH_MODE") == "touch";
	const decorated: boolean = env.get("BENCH_UI") == "default";
	const white: Color = rgba(1.0, 1.0, 1.0, 0.5);
	const border: float32 = (HEIGHT as float32) * 0.05 * 90.0 / (BUTTONS as float32) / 100.0;
	let icon: Texture | null = null;
	if (decorated) {
		const sheet = loadImageFile(env.get("BENCH_IMAGE"));
		const image: uint32 = makeImage(sheet.pixels as Readonly<Span<uint32>>, sheet.width, sheet.height);
		icon = Texture.adopt(image, makeView(image), sheet.width, sheet.height);
	}
	const w: float32 = (WIDTH as float32) * 0.9 / (BUTTONS as float32);
	const h: float32 = (HEIGHT as float32) * 0.9 / (BUTTONS as float32);
	const cellW: float32 = w * 1.1;
	const cellH: float32 = h * 1.1;
	const left: float32 = ((WIDTH as float32) - cellW * (BUTTONS as float32)) * 0.5;
	const top: float32 = ((HEIGHT as float32) - cellH * (BUTTONS as float32)) * 0.5;
	const red: Color = rgba(0.5, 0.2, 0.2, 1.0);
	const blue: Color = rgba(0.2, 0.2, 0.5, 1.0);
	for (let column: int32 = 0; column < BUTTONS; column++) {
		for (let row: int32 = 0; row < BUTTONS; row++) {
			const modulus: int32 = column > 1 ? column : 1;
			const colour: Color = hsl(((row % modulus) as float32) / (BUTTONS as float32) * 360.0, 0.9, 0.8);
			const box = s.rect(w, h, colour)
				.at(left + (column as float32) * cellW + w * 0.05, top + (row as float32) * cellH + h * 0.05);
			if (decorated) {
				const x: float32 = left + (column as float32) * cellW + w * 0.05;
				const y: float32 = top + (row as float32) * cellH + h * 0.05;
				const edges: BorderWidths = {
					left: snap(x + border) - snap(x),
					top: snap(y + border) - snap(y),
					right: snap(x + w) - snap(x + w - border),
					bottom: snap(y + h) - snap(y + h - border),
				};
				if (edges.left + edges.top + edges.right + edges.bottom > 0.0) {
					box.setBoxStyle(BoxStyle.create(CornerRadii.uniform(0.0), edges, white));
				}
				if (icon !== null && (column + row) % 4 == 0) {
					box.addChild(s.sprite(tile(icon, w, h)).at(0.0, 0.0));
				}
			}
			const head: string = `${column}, `;
			const tail: string = `${row}`;
			const label = s.label(head + tail, FONT_SIZE, red).at(2.0, 0.0);
			label.setTextRuns(runs(head.length as int32, tail.length as int32, red, blue));
			box.addChild(label);
			s.add(box);
			labels.push(label);
			lengths.push((head.length as int32) * 1000 + (tail.length as int32));
		}
	}
	console.log(`bench: ${BUTTONS * BUTTONS} buttons, touch ${touch ? 1 : 0}, decorated ${decorated ? 1 : 0}`);
	scene = s;
	frameLog = startFrameTimeLog(positiveEnv("BENCH_SECONDS", 30));
}

function frame(): void {
	if (scene === null) { return; }
	const done: boolean = logFrameTime(frameLog, performance.now());
	frames = frames + 1;
	if (touch) {
		const flip: boolean = frames % 2 == 0;
		const first: Color = flip ? rgba(0.6, 0.3, 0.3, 1.0) : rgba(0.5, 0.2, 0.2, 1.0);
		const second: Color = flip ? rgba(0.3, 0.3, 0.6, 1.0) : rgba(0.2, 0.2, 0.5, 1.0);
		for (let k: int32 = 0; k < labels.length; k++) {
			const both: int32 = lengths[k];
			labels[k].setTextRuns(runs(both / 1000, both % 1000, first, second));
		}
	}
	scene.tick(DT);
	scene.present();
	if (done) { exit(0); }
}

setPresentMode(PresentMode.AutoNoVsync);
voidRunConfigured(WIDTH, HEIGHT, positiveEnv("BENCH_SAMPLES", 1), 0, init, frame);
