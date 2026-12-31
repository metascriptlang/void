// msc build -d:voidCpu -d:voidWatch tests/cpu/frameTime.ms --danger --lto=thin --output=out/frameTime
// Run: the p50 of 40 frames of each scene at 416x496, and its last picture in out/frameTime-<scene>.ppm.
// Instructions a frame are told where the system counts them, for a machine that is busy.
import { writeFileBytes } from "std/fs";
import { Buffer } from "std/core/buffer";
import { instructionsRetired } from "./instructions.h";
import { doorReadScreen } from "../../src/gpu/doorGpu";
import { gfxSetup } from "../../src/host/gpu";
import "../../src/host/gpuWindow";
import { BorderWidths, BoxStyle, CornerRadii } from "../../src/void2d/boxStyle";
import { setup2d } from "../../src/void2d/draw";
import { Scene2D } from "../../src/void2d/node";
import { rgba } from "../../src/void2d/types";
import "../../src/void2d/scene";
import "../../src/void2d/render";

@include("../../src/host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;
@include("../../src/platform/watchos/watchProducer.h");
extern function voidWatchInit(width: int32, height: int32, scale: float32): void;
extern function voidWatchFrame(seconds: float64): boolean;

const WIDTH: int32 = 416;
const HEIGHT: int32 = 496;
const FRAMES = 40;
const SCENES = ["boxes", "text", "shadows"];

let scenes: Scene2D[] = [];
let shown = 0;

function cards(text: boolean, shadow: boolean): Scene2D {
	const s = Scene2D.create(rgba(0.08, 0.09, 0.12, 1.0));
	for (let i = 0; i < 8; i++) {
		const top: float32 = 6.0 + (i as float32) * 61.0;
		const card = s.rect(392.0, 54.0, rgba(0.20, 0.23, 0.30, 1.0)).at(12.0, top);
		const style = BoxStyle.create(
			CornerRadii.uniform(16.0),
			BorderWidths.uniform(1.0),
			rgba(0.35, 0.40, 0.50, 1.0),
		);
		card.setBoxStyle(
			shadow ? style.castShadow(rgba(0.0, 0.0, 0.0, 0.5), 6.0, 0.0, 2.0) : style,
		);
		s.add(card);
		if (text) {
			s.add(
				s.label("Morning run 5.2 km", 22.0, rgba(0.95, 0.96, 1.0, 1.0)).at(28.0, top + 4.0),
			);
			s.add(
				s.label("32 min, 148 bpm", 16.0, rgba(0.60, 0.66, 0.78, 1.0)).at(28.0, top + 30.0),
			);
		}
	}
	return s;
}

function init(): void {
	gfxSetup();
	setup2d();
	scenes = [cards(false, false), cards(true, false), cards(false, true)];
}

function save(name: string): void {
	const pixels: uint8[] = new Array(WIDTH * HEIGHT * 4);
	doorReadScreen(pixels);
	const head = `P6\n${WIDTH} ${HEIGHT}\n255\n`;
	const bytes = Buffer.alloc(head.length + WIDTH * HEIGHT * 3);
	for (let i = 0; i < head.length; i++) {
		bytes.writeUInt8(head.charCodeAt(i), i);
	}
	for (let p = 0; p < WIDTH * HEIGHT; p++) {
		for (let c = 0; c < 3; c++) {
			bytes.writeUInt8(pixels[p * 4 + c], head.length + p * 3 + c);
		}
	}
	if (!writeFileBytes(`out/frameTime-${name}.ppm`, bytes).ok) {
		console.log("cannot write the picture");
	}
}

voidRun(208, 248, init, () => scenes[shown].presentAt(1.0));
voidWatchInit(WIDTH, HEIGHT, 1.0);
for (let i = 0; i < SCENES.length; i++) {
	shown = i;
	const times: float64[] = [];
	const before = instructionsRetired();
	for (let frame = 0; frame < FRAMES; frame++) {
		const started = performance.now();
		voidWatchFrame(0.0);
		times.push(performance.now() - started);
	}
	const each = ((instructionsRetired() - before) as float64) / 1.0e6 / FRAMES;
	times.sort((a, b) => a - b);
	const p50 = times[FRAMES / 2].toFixed(2);
	const least = times[0].toFixed(2);
	console.log(`${SCENES[i]}: ${p50} ms, least ${least}, ${each.toFixed(2)} M instructions`);
	save(SCENES[i]);
}
