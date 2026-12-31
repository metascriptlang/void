// A CPU build's window (-d:voidCpu), judged from outside Void: what the system shows of it, a click, and
// a new size. It ends by itself, with exit 0 when every check held.
import { exit } from "std/process";
import { gfxSetup, fbHeight, fbWidth } from "../../src/host/gpu";
import "../../src/host/gpuWindow";
import { AppEvent, AppEventType, onAppEvent, requestQuit } from "../../src/host/window";
import { setup2d } from "../../src/void2d/draw";
import { NodeRef, Scene2D } from "../../src/void2d/node";
import { rgba } from "../../src/void2d/types";
import "../../src/void2d/scene";
import "../../src/void2d/render";
import {
	cpuHostCapture,
	cpuHostClick,
	cpuHostHeight,
	cpuHostPixel,
	cpuHostResize,
	cpuHostSave,
	cpuHostWidth,
} from "./cpuWindowHost.h";

when (macos) {
	@compile("./cpuWindowHost.m", "-fobjc-arc");
} else {
	when (linux) { @passL("-lXtst"); }
}

@include("../../src/host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

const RED = 0xFF0000;
const GREEN = 0x00FF00;
const BLUE = 0x0000FF;
const WAIT_FRAMES = 300;

let scene: Scene2D | null = null;
let button: NodeRef | null = null;
let step = 0;
let waited = 0;
let started = 0.0;
let shown = 0;
let clickedX: float32 = -1.0;

function onEvent(e: AppEvent): void {
	const target = button;
	if (e.type != AppEventType.MouseDown || target === null) {
		return;
	}
	clickedX = e.mouseX;
	target.setColor(rgba(0.0, 1.0, 0.0, 1.0));
}

function init(): void {
	gfxSetup();
	setup2d();
	onAppEvent(onEvent);
	const s = Scene2D.create(rgba(0.0, 0.0, 1.0, 1.0));
	const node = s.rect(100.0, 60.0, rgba(1.0, 0.0, 0.0, 1.0)).at(20.0, 10.0);
	s.add(node);
	button = node;
	scene = s;
}

// A display may map a colour, so a channel counts as full above 200 and as empty below 90.
function looksLike(pixel: int32, color: int32): boolean {
	for (let shift = 0; shift < 24; shift += 8) {
		const got = (pixel >> shift) & 255;
		if (((color >> shift) & 255) == 255 ? got < 200 : got > 90) {
			return false;
		}
	}
	return pixel >= 0;
}

function shows(box: int32): boolean {
	return (
		cpuHostCapture() != 0 &&
		cpuHostWidth() == fbWidth() &&
		cpuHostHeight() == fbHeight() &&
		looksLike(cpuHostPixel(70, 40), box) &&
		looksLike(cpuHostPixel(21, 11), box) &&
		looksLike(cpuHostPixel(118, 68), box) &&
		looksLike(cpuHostPixel(5, 5), BLUE) &&
		looksLike(cpuHostPixel(125, 40), BLUE) &&
		looksLike(cpuHostPixel(fbWidth() - 5, 100), BLUE) &&
		looksLike(cpuHostPixel(200, fbHeight() - 5), BLUE)
	);
}

function until(done: boolean, what: string, picture: string): void {
	waited += 1;
	if (done) {
		cpuHostSave(`out/cpuWindow-${picture}.ppm`);
		step += 1;
		waited = 0;
		return;
	}
	if (waited > WAIT_FRAMES) {
		cpuHostSave("out/cpuWindow-failed.ppm");
		console.log(
			`FAIL CPU window: gave up waiting for ${what}; the window shows ` +
				`${cpuHostWidth()}x${cpuHostHeight()} of ${fbWidth()}x${fbHeight()}, ` +
				`${cpuHostPixel(70, 40)} in the box and ${cpuHostPixel(5, 5)} beside it`,
		);
		exit(1);
	}
}

// AppKit carries a posted click through screen coordinates, which move it by part of a pixel.
function advance(): void {
	if (step == 0) {
		until(shows(RED), "a red box on blue", "start");
		if (step == 1) {
			cpuHostClick(70, 40);
		}
	} else if (step == 1) {
		until(
			Math.abs(clickedX - 70.0) < 2.0 && shows(GREEN),
			`a click at 70 (told ${clickedX}) to turn it green`,
			"clicked",
		);
		if (step == 2) {
			cpuHostResize(400, 260);
		}
	} else if (step == 2) {
		until(
			fbWidth() == 400 && fbHeight() == 260 && shows(GREEN),
			"the window at 400x260",
			"resized",
		);
		started = performance.now();
		shown = 0;
	} else if (step == 3 && shown == 60) {
		const each = (performance.now() - started) / 60.0;
		if (each < 4.0 || each > 60.0) {
			console.log(`FAIL CPU window: a frame every ${each.toFixed(1)} ms`);
			exit(1);
		}
		console.log(
			`PASS CPU window: shown, clicked, resized, a frame every ${each.toFixed(1)} ms`,
		);
		requestQuit();
		step += 1;
	}
}

function frame(): void {
	const s = scene;
	if (s === null) {
		return;
	}
	s.presentAt(1.0);
	shown += 1;
	advance();
}

voidRun(320, 200, init, frame);
