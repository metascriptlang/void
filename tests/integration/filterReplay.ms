import { gfxSetup } from "../../src/host/gpu";
import { DOOR_STAT_PASSES, doorFrameStat } from "../../src/gpu/doorGpu";
import { contextGeneration, loseContext } from "../../src/gpu/door";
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
	full: boolean;
	px: int32;
	leftRgb: int32;
	rightRgb: int32;
	siblingRgb: int32;
	extraRgb: int32;
	shiftRgb: int32;
}

const WIDTH: int32 = 256;
const HEIGHT: int32 = 160;
const RED: int32 = 0xFF0000;
const GREEN: int32 = 0x00FF00;
const BLUE: int32 = 0x0000FF;
const YELLOW: int32 = 0xFFFF00;
const BLACK: int32 = 0x000000;
const PHASES: Phase[] = [
	{ name: "initial", full: true, px: 1, leftRgb: RED, rightRgb: BLACK, siblingRgb: BLUE, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "clean", full: false, px: 1, leftRgb: RED, rightRgb: BLACK, siblingRgb: BLUE, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "sibling", full: false, px: 1, leftRgb: RED, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "mask", full: true, px: 1, leftRgb: RED, rightRgb: RED, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "maskClean", full: false, px: 1, leftRgb: RED, rightRgb: RED, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "content", full: true, px: 1, leftRgb: GREEN, rightRgb: RED, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "contentClean", full: false, px: 1, leftRgb: GREEN, rightRgb: RED, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "size", full: true, px: 1, leftRgb: GREEN, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "sizeClean", full: false, px: 1, leftRgb: GREEN, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "dpi", full: true, px: 2, leftRgb: GREEN, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "dpiClean", full: false, px: 2, leftRgb: GREEN, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "context", full: true, px: 2, leftRgb: GREEN, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "contextClean", full: false, px: 2, leftRgb: GREEN, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: BLACK, shiftRgb: BLACK },
	{ name: "splice", full: false, px: 2, leftRgb: GREEN, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: YELLOW, shiftRgb: BLACK },
	{ name: "spliceClean", full: false, px: 2, leftRgb: GREEN, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: YELLOW, shiftRgb: BLACK },
	{ name: "inside", full: true, px: 2, leftRgb: YELLOW, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: YELLOW, shiftRgb: BLACK },
	{ name: "insideClean", full: false, px: 2, leftRgb: YELLOW, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: YELLOW, shiftRgb: BLACK },
	{ name: "ancestor", full: true, px: 2, leftRgb: BLACK, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: YELLOW, shiftRgb: YELLOW },
	{ name: "ancestorClean", full: false, px: 2, leftRgb: BLACK, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: YELLOW, shiftRgb: YELLOW },
	{ name: "far", full: false, px: 2, leftRgb: BLACK, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: YELLOW, shiftRgb: YELLOW },
	{ name: "farClean", full: false, px: 2, leftRgb: BLACK, rightRgb: BLACK, siblingRgb: GREEN, extraRgb: YELLOW, shiftRgb: YELLOW },
];

const scene = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
const holder = scene.add(scene.group());
const mask = holder.addChild(scene.rect(10.0, 20.0, rgba(1.0, 1.0, 1.0, 1.0))
	.at(20.0, 20.0).setVisible(false));
const filtered = holder.addChild(scene.rect(20.0, 20.0, rgba(1.0, 0.0, 0.0, 1.0))
	.at(20.0, 20.0).setFilter(mask.asMaskFilter(false)));
const inner = filtered.addChild(scene.rect(10.0, 20.0, rgba(1.0, 0.0, 0.0, 1.0)));
const other = scene.add(scene.group());
other.addChild(scene.rect(15.0, 15.0, rgba(1.0, 0.0, 1.0, 1.0)).at(100.0, 50.0));
const sibling = scene.add(scene.rect(20.0, 20.0, rgba(0.0, 0.0, 1.0, 1.0))
	.at(60.0, 20.0));
let stage: int32 = 0;
let fullPasses: int64 = 0;
let lastTargets: int32 = 0;
let generationBefore: int32 = 0;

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

function edit(name: string): void {
	if (name.equals("sibling")) { sibling.setColor(rgba(0.0, 1.0, 0.0, 1.0)); }
	if (name.equals("mask")) { mask.setSize(20.0, 20.0); }
	if (name.equals("content")) { inner.setColor(rgba(0.0, 1.0, 0.0, 1.0)); }
	if (name.equals("size")) { filtered.setSize(10.0, 20.0); }
	if (name.equals("inside")) {
		filtered.addChild(scene.rect(10.0, 20.0, rgba(1.0, 1.0, 0.0, 1.0)));
	}
	if (name.equals("ancestor")) {
		holder.move(30.0, 0.0);
		scene.add(scene.rect(10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)).at(5.0, 60.0));
	}
	if (name.equals("far")) {
		other.move(10.0, 0.0);
		scene.add(scene.rect(10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)).at(20.0, 60.0));
	}
	if (name.equals("splice")) {
		scene.add(scene.rect(20.0, 20.0, rgba(1.0, 1.0, 0.0, 1.0)).at(100.0, 20.0));
	}
}

function frame(): void {
	if (stage < 0 || stage >= (PHASES.length as int32)) {
		fail("unexpected frame");
	}
	const phase = PHASES[stage];
	edit(phase.name);
	if (stage == 0) { generationBefore = contextGeneration(); }
	scene.presentAt(phase.px as float32);
	const passes = doorFrameStat(DOOR_STAT_PASSES);
	if (stage == 0) {
		fullPasses = passes;
		if (fullPasses < 2) { fail(`initial executed ${passes} passes, no filter target ran`); }
	}
	const expected = phase.full ? fullPasses : 1;
	if (passes != expected) {
		fail(`${phase.name} executed ${passes} passes, expected ${expected}`);
	}
	if (phase.name.equals("context") && contextGeneration() != generationBefore + 1) {
		fail("the context generation did not advance");
	}
	const targets = scene.view.context.targetCommandTotal;
	if (targets <= 0) { fail("filtered recording lost its target commands"); }
	if (!phase.full && targets != lastTargets) {
		fail("retained frame replaced the recorded target commands");
	}
	lastTargets = targets;
	if (voidCaptureGrab(0) != 1) { fail("capture after commit failed"); }
	if (voidCaptureWidth(0) != WIDTH || voidCaptureHeight(0) != HEIGHT) {
		fail("captured framebuffer differs from configured dimensions");
	}
	const k = phase.px;
	checkRgb(25 * k, 30 * k, phase.leftRgb);
	checkRgb(35 * k, 30 * k, phase.rightRgb);
	checkRgb(65 * k, 30 * k, phase.siblingRgb);
	checkRgb(110 * k, 30 * k, phase.extraRgb);
	checkRgb(55 * k, 30 * k, phase.shiftRgb);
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
	if (phase.name.equals("dpiClean")) { loseContext(); }
	stage++;
	if (stage == (PHASES.length as int32)) {
		scene.close();
		console.log("PASS filterReplay: reuse after clean, sibling, mask, content, size, dpi, " +
			"context, splice, inside, ancestor and far edits");
		voidCaptureExit(0);
	}
}

when (!testBuild) {
	voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
}
