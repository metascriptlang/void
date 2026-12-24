// Void's counterpart of GPUI's crates/gpui/examples/paths_bench.rs (docs/VOID2D.md row V1): 2000 copies of one ten-point
// star on top of each other, each its own path under a downward Oklab gradient, 0xFACC15 to 70% and 0xD56D0C at 100%,
// in a 1024x768 window at scale 1.
//
// GPUI paints every path again each frame. BENCH_MODE=static leaves the nodes alone, which is what a Void app whose
// drawing does not change does; BENCH_MODE=move shifts every star by a pixel and back, so each is placed again.
// BENCH_SPREAD=1 lays the stars out 50 across at a fifth of the size instead, where few overlap, as an app's shapes do.
// BENCH_SECONDS (30). bevyBase/probe.m prints the per-second CPU and GPU lines.

import { env, exit } from "std/process";
import { gfxSetup } from "../../src/host/gpu";
import { BlendMode } from "../../src/gpu/state";
import { setup2d, preparePipelines } from "../../src/void2d/draw";
import { NodeRef, Scene2D } from "../../src/void2d/node";
import { add, create, present, tick } from "../../src/void2d/scene";
import { Color, Vec2, rgba, vec2 } from "../../src/void2d/types";
import { GradientSpace } from "../../src/void2d/gradient";
import { fillGradientPolygonStops } from "../../src/void2d/graphics";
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

const STARS: int32 = 2000;
const DOWN: float32 = 1.5707964;

let scene: Scene2D | null = null;
let stars: Vec<NodeRef> = [];
let moving: boolean = false;
let spread: boolean = false;
let frames: int32 = 0;
let frameLog: FrameTimeLog = startFrameTimeLog(1);

function init(): void {
	gfxSetup();
	setup2d();
	const prepared: Vec<BlendMode> = [BlendMode.Alpha];
	preparePipelines(prepared);
	moving = env.get("BENCH_MODE") == "move";
	spread = env.get("BENCH_SPREAD") == "1";
	const s = Scene2D.create(rgba(1.0, 1.0, 1.0, 1.0));
	let points: Vec2[] = [
		vec2(350.0, 100.0), vec2(370.0, 160.0), vec2(430.0, 160.0), vec2(380.0, 200.0), vec2(400.0, 260.0),
		vec2(350.0, 220.0), vec2(300.0, 260.0), vec2(320.0, 200.0), vec2(270.0, 160.0), vec2(330.0, 160.0),
	];
	if (spread) {
		for (let k: int32 = 0; k < (points.length as int32); k++) {
			points[k] = vec2((points[k].x - 270.0) * 0.2, (points[k].y - 100.0) * 0.2);
		}
	}
	const yellow: Color = rgba(250.0 / 255.0, 204.0 / 255.0, 21.0 / 255.0, 1.0);
	const orange: Color = rgba(213.0 / 255.0, 109.0 / 255.0, 12.0 / 255.0, 1.0);
	for (let k: int32 = 0; k < STARS; k++) {
		const star = s.graphics();
		star.fillGradientPolygonStops(points, yellow, yellow, orange, 0.7, DOWN, GradientSpace.Oklab);
		star.setPosition(across(k), down(k));
		stars.push(s.add(star));
	}
	console.log(`bench: ${STARS} stars, moving ${moving ? 1 : 0}`);
	scene = s;
	frameLog = startFrameTimeLog(positiveEnv("BENCH_SECONDS", 30));
}

function across(k: int32): float32 { return spread ? (k % 50) as float32 * 20.0 : 0.0; }

function down(k: int32): float32 { return spread ? (k / 50) as float32 * 19.0 : 0.0; }

function frame(): void {
	if (scene === null) { return; }
	const done: boolean = logFrameTime(frameLog, performance.now());
	frames = frames + 1;
	if (moving) {
		const x: float32 = (frames % 2) as float32;
		for (let k: int32 = 0; k < STARS; k++) { stars[k].setPosition(across(k) + x, down(k)); }
	}
	scene.tick((1.0 / 60.0) as float32);
	scene.present();
	if (done) { exit(0); }
}

voidRunConfigured(1024, 768, 1, 0, init, frame);
