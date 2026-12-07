// benchSpritesMoving's scene and physics (docs/VOID2D.md "Bevy baseline") driven offscreen, like
// uiGridOffscreen.ms, so the frame's CPU cost repeats on the dummy backend: every bird's position is
// written each frame, then the scene is prepared and recorded into a target. White tiles stand for
// the texture, which the dummy backend never samples.
//
// BENCH_COUNT (10000), BENCH_FRAMES (300). Prints one SPRITES line: medians of frames 30 on, whole frame and its three parts (the
// position writes, prepare, drawTarget with the submit).

import { env } from "std/process";
import { Scene2D, NodeRef, clearChanges, retryRefused } from "../../src/void2d/node";
import { tick, drawTarget, paint } from "../../src/void2d/scene";
import { refreshScopes } from "../../src/void2d/render";
import { setup2d, prepare } from "../../src/void2d/draw";
import { rgba, whiteTile } from "../../src/void2d/types";
import { RenderTarget } from "../../src/gpu/target";
import { PixelFormat, doorSetup, doorSubmitFrame } from "../../src/gpu/doorGpu.ms";
import { void2dFrameEnd } from "../../src/void2d/batcher";

const WIDTH: int32 = 1800;
const HEIGHT: int32 = 1080;
const BIRD: float32 = 38.4;
const HALF: float32 = 19.2;
const GRAVITY: float32 = 980.0;
const MAX_VELOCITY: float32 = 750.0;
const DT: float32 = (1.0 / 60.0) as float32;

let seed: uint32 = 42;

function unit(): float32 {
	seed = seed ^ (seed << 13);
	seed = seed ^ (seed >> 17);
	seed = seed ^ (seed << 5);
	return ((seed >> 8) as float32) / 16777216.0;
}

function envInt(name: string, fallback: int32): int32 {
	return env.get(name) == "" ? fallback : parseInt(env.get(name)) as int32;
}

doorSetup(null, null, 2, 0, 1);
setup2d();
const target = RenderTarget.allocate(WIDTH, HEIGHT, PixelFormat.Rgba8, false);
const count: int32 = envInt("BENCH_COUNT", 10000);
const total: int32 = envInt("BENCH_FRAMES", 300);
const scene = Scene2D.create(rgba(0.08, 0.09, 0.11, 1.0));
let birds: Vec<NodeRef> = [];
let xs: Vec<float32> = [];
let ys: Vec<float32> = [];
let vxs: Vec<float32> = [];
let vys: Vec<float32> = [];
for (let k: int32 = 0; k < count; k++) {
	const bird = scene.sprite(whiteTile(BIRD, BIRD)).at(0.0, 0.0);
	scene.add(bird);
	birds.push(bird);
	xs.push(HALF);
	ys.push(HALF);
	vxs.push(MAX_VELOCITY * (unit() - 0.5));
	vys.push(0.0);
}
const w: float32 = WIDTH as float32;
const h: float32 = HEIGHT as float32;
let times: Vec<float64> = [];
let moveTimes: Vec<float64> = [];
let paintTimes: Vec<float64> = [];
let prepareTimes: Vec<float64> = [];
let drawTimes: Vec<float64> = [];
for (let frames: int32 = 1; frames <= total; frames++) {
	const t0 = performance.now();
	for (let k: int32 = 0; k < count; k++) {
		let x: float32 = xs[k];
		let y: float32 = ys[k];
		let vx: float32 = vxs[k];
		let vy: float32 = vys[k];
		x = x + vx * DT;
		y = y + vy * DT;
		vy = vy + GRAVITY * DT;
		const top: float32 = y - HALF;
		if ((vx > 0.0 && x + HALF > w) || (vx <= 0.0 && x - HALF < 0.0)) { vx = -vx; }
		if (vy > 0.0 && y + HALF > h) { vy = -vy; }
		if (top < 0.0 && vy < 0.0) { vy = 0.0; }
		xs[k] = x;
		ys[k] = y;
		vxs[k] = vx;
		vys[k] = vy;
		birds[k].setPosition(x - HALF, y - HALF);
	}
	const t1 = performance.now();
	scene.tick(DT);
	scene.paint(w, h, 1.0);
	const tp = performance.now();
	scene.refreshScopes();
	scene.view.context.prepare();
	scene.clearChanges();
	scene.retryRefused();
	const t2 = performance.now();
	scene.drawTarget(target);
	doorSubmitFrame();
	void2dFrameEnd();
	const t3 = performance.now();
	times.push(t3 - t0);
	moveTimes.push(t1 - t0);
	paintTimes.push(tp - t1);
	prepareTimes.push(t2 - tp);
	drawTimes.push(t3 - t2);
}
function median(all: Vec<float64>): float64 {
	let kept: Vec<float64> = [];
	for (let k: int32 = 30; k < all.length; k++) { kept.push(all[k]); }
	kept.sortBy((a: float64, b: float64): number => a - b);
	return kept[(kept.length as int32) / 2];
}
console.log(`SPRITES count=${count} frames=${times.length - 30} medianMs=${median(times)} moveMs=${median(moveTimes)} paintMs=${median(paintTimes)} uploadMs=${median(prepareTimes)} drawMs=${median(drawTimes)} patches=${scene.patches} splices=${scene.splices} retiled=${scene.retiled}`);
