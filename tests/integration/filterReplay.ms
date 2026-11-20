import { gfxSetup } from "../../src/host/gpu";
import { DOOR_STAT_PASSES, doorFrameStat } from "../../src/gpu/doorGpu";
import { setup2d } from "../../src/void2d/draw";
import {
	Scene2D, rect, at, setVisible, setFilter, asMaskFilter, setColor, setSize,
} from "../../src/void2d/node";
import { create, add, close, presentAt } from "../../src/void2d/scene";
import { rgba } from "../../src/void2d/types";
import {
	voidCaptureBackend, voidCaptureGrab, voidCaptureWidth, voidCaptureHeight,
	voidCapturePixel, voidCaptureSlotsDiffer, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, samples: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

struct Phase {
	name: string;
	passes: int64;
	rightRgb: int32;
	siblingRgb: int32;
}

const WIDTH: int32 = 256;
const HEIGHT: int32 = 160;
const RED: int32 = 0xFF0000;
const GREEN: int32 = 0x00FF00;
const BLUE: int32 = 0x0000FF;
const BLACK: int32 = 0x000000;
const PHASES: Phase[] = [
	{ name: "initial", passes: 4, rightRgb: BLACK, siblingRgb: BLUE },
	{ name: "clean", passes: 1, rightRgb: BLACK, siblingRgb: BLUE },
	{ name: "sibling", passes: 1, rightRgb: BLACK, siblingRgb: GREEN },
	{ name: "mask", passes: 4, rightRgb: RED, siblingRgb: GREEN },
];

const scene = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
const mask = scene.add(scene.rect(10.0, 20.0, rgba(1.0, 1.0, 1.0, 1.0))
	.at(20.0, 20.0).setVisible(false));
scene.add(scene.rect(20.0, 20.0, rgba(1.0, 0.0, 0.0, 1.0))
	.at(20.0, 20.0).setFilter(mask.asMaskFilter(false)));
const sibling = scene.add(scene.rect(20.0, 20.0, rgba(0.0, 0.0, 1.0, 1.0))
	.at(60.0, 20.0));
let stage: int32 = 0;
let initialTargetCommands: int32 = 0;

function fail(message: string): never {
	console.log(`FAIL filterReplay stage ${stage}: ${message}`);
	scene.close();
	voidCaptureExit(1);
	throw new Error("filterReplay failure exit returned");
}

function checkRgb(x: int32, y: int32, expected: int32): void {
	const pixel = voidCapturePixel(0, x, y);
	if (pixel < 0) { fail(`invalid captured pixel at ${x},${y}`); }
	const actual = ((pixel >> 8) & 0xFFFFFF) as int32;
	console.log(`PIXEL filterReplay stage=${stage} (${x},${y}) ` +
		`RGB=${actual} expected=${expected}`);
	if (actual != expected) {
		fail(`pixel at ${x},${y} is ${actual}, expected ${expected}`);
	}
}

function init(): void {
	if (voidCaptureBackend() == 0) { fail("no supported readback backend"); }
	gfxSetup();
	setup2d();
}

function frame(): void {
	if (stage < 0 || stage >= (PHASES.length as int32)) {
		fail("unexpected frame");
	}
	const phase = PHASES[stage];
	if (stage == 2) { sibling.setColor(rgba(0.0, 1.0, 0.0, 1.0)); }
	if (stage == 3) { mask.setSize(20.0, 20.0); }
	scene.presentAt(1.0);
	const passes = doorFrameStat(DOOR_STAT_PASSES);
	if (passes != phase.passes) {
		fail(`${phase.name} executed ${passes} passes, expected ${phase.passes}`);
	}
	const targets = scene.context.targetCommandTotal;
	if (targets <= 0) { fail("filtered recording lost its target commands"); }
	if (stage == 0) { initialTargetCommands = targets; }
	if ((stage == 1 || stage == 2) && targets != initialTargetCommands) {
		fail("retained frame replaced the recorded target commands");
	}
	if (voidCaptureGrab(0) != 1) { fail("capture after commit failed"); }
	if (voidCaptureWidth(0) != WIDTH || voidCaptureHeight(0) != HEIGHT) {
		fail("captured framebuffer differs from configured dimensions");
	}
	checkRgb(25, 30, RED);
	checkRgb(35, 30, phase.rightRgb);
	checkRgb(65, 30, phase.siblingRgb);
	checkRgb(0, 0, BLACK);
	if (stage == 0) {
		if (voidCaptureGrab(1) != 1 || voidCaptureSlotsDiffer() != 0) {
			fail("initial repeated capture differs in RGB");
		}
	}
	if (stage == 1 && voidCaptureSlotsDiffer() != 0) {
		fail("clean replay differs from initial full-frame RGB");
	}
	console.log(`PASS filterReplay ${phase.name} passes=${passes} ` +
		`recordedTargets=${targets}`);
	stage++;
	if (stage == (PHASES.length as int32)) {
		scene.close();
		console.log("PASS filterReplay: clean/sibling reuse and mask invalidation");
		voidCaptureExit(0);
	}
}

when (!testBuild) {
	voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
}
