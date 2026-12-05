import { env } from "std/process";
import { Scene2D, NodeRef } from "../../src/void2d/node";
import { tick, drawTarget, prepare } from "../../src/void2d/scene";
import { setup2d } from "../../src/void2d/draw";
import { Color, rgba } from "../../src/void2d/types";
import { TextRun, UnderlineStyle } from "../../src/void2d/textLayout";
import { DEFAULT_FONT } from "../../src/void2d/font";
import { RenderTarget } from "../../src/gpu/target";
import { PixelFormat, doorSetup, doorSubmitFrame } from "../../src/gpu/doorGpu.ms";
import { void2dFrameEnd } from "../../src/void2d/batcher";

const WIDTH: int32 = 1800;
const HEIGHT: int32 = 1080;
const BUTTONS: int32 = 110;
const FONT_SIZE: float32 = 7.0;
const DT: float32 = (1.0 / 60.0) as float32;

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
		underlineStyle: UnderlineStyle.Solid, strikethrough: clear, overline: clear,
	};
}

function runs(columnLength: int32, rowLength: int32, first: Color, second: Color): TextRun[] {
	return [run(columnLength, first), run(rowLength, second)];
}


let labels: Vec<NodeRef> = [];
let lengths: Vec<int32> = [];

function build(): Scene2D {
	const s = Scene2D.create(rgba(0.08, 0.09, 0.11, 1.0));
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
	return s;
}

doorSetup(null, null, 2, 0, 1);
setup2d();
const target = RenderTarget.allocate(WIDTH, HEIGHT, PixelFormat.Rgba8, false);
const scene = build();
const touch: boolean = env.get("BENCH_MODE") == "touch";
const total: int32 = parseInt(env.get("BENCH_FRAMES") == "" ? "300" : env.get("BENCH_FRAMES")) as int32;
let times: Vec<float64> = [];
for (let frames: int32 = 1; frames <= total; frames++) {
	const t0 = performance.now();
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
	scene.prepare(WIDTH as float32, HEIGHT as float32, 1.0);
	scene.drawTarget(target);
	doorSubmitFrame();
	void2dFrameEnd();
	times.push(performance.now() - t0);
}
let kept: Vec<float64> = [];
for (let k: int32 = 30; k < times.length; k++) { kept.push(times[k]); }
kept.sortBy((a: float64, b: float64): number => a - b);
console.log(`UIGRID mode=${touch ? "touch" : "static"} frames=${kept.length} medianMs=${kept[(kept.length as int32) / 2]} minMs=${kept[0]}`);
