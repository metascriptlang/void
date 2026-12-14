// Two overlapping half-transparent children, red under blue, composited as one subtree through
// CSS brightness(1.4), contrast(0.5) and an identity colour-matrix filter, judged per region
// against the composite worked out here: the filter acts on the unpremultiplied colour. The
// colours stay inside 0..1 under every filter, because void2d does not clamp the unpremultiplied
// result yet (.inbox/void/2026-12-14-void2d-colour-pipeline-clamps-after-premultiplying.md). Run
// on the Mac:
//   msc build tests/integration/colorMatrixFilter.ms --release \
//     --output=out/colorMatrixFilter.exe && out/colorMatrixFilter.exe

import { gfxSetup } from "../../src/host/gpu";
import { setup2d } from "../../src/void2d/draw";
import { Scene2D, NodeRef, setFilter } from "../../src/void2d/node";
import { presentAt } from "../../src/void2d/scene";
import { Color, colorMatrixFilter, rgba } from "../../src/void2d/types";
import { Mat4, identity } from "../../src/math/math3d";
import {
	voidCaptureBackend, voidCaptureGrab, voidCaptureWidth, voidCaptureHeight, voidCapturePixel,
	voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, samples: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 120;
const SIDE: float32 = 60.0;
const SHIFT: float32 = 30.0;
const TOP: float32 = 20.0;
const COLUMNS: float32[] = [10.0, 110.0, 210.0];
const MARGIN: int32 = 2;
const TOLERANCE: float64 = 2.0;
const DARK: Color = { r: 0.0, g: 0.0, b: 0.0, a: 1.0 };

let scene: Scene2D | null = null;
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL colorMatrixFilter: ${message}`);
	voidCaptureExit(1);
}

function scaled(k: float32): Mat4 {
	return { ...identity(), m11: k, m22: k, m33: k };
}

function card(s: Scene2D, x: float32): NodeRef {
	const g = s.group().at(x, TOP);
	g.addChild(s.rect(SIDE, SIDE, rgba(0.6, 0.0, 0.0, 0.5)));
	g.addChild(s.rect(SIDE, SIDE, rgba(0.0, 0.0, 0.6, 0.5)).at(SHIFT, SHIFT));
	s.add(g);
	return g;
}

function build(): Scene2D {
	const s = Scene2D.create(DARK);
	card(s, COLUMNS[0]).setFilter(colorMatrixFilter(scaled(1.4)));
	card(s, COLUMNS[1]).setFilter(colorMatrixFilter(scaled(0.5), rgba(0.25, 0.25, 0.25, 0.0)));
	const plain = card(s, COLUMNS[2]).setFilter(colorMatrixFilter(identity()));
	if (plain.scene.filters[plain.id.index].steps.length != 0) {
		fail("an identity colour matrix kept a filter step, so it would cost a target");
	}
	return s;
}

function init(): void {
	gfxSetup();
	setup2d();
	console.log(`BACKEND ${voidCaptureBackend()}`);
	if (voidCaptureBackend() == 0) {
		console.log("SKIP this build has no readback path");
		voidCaptureExit(3);
	}
}

function channel(pixel: int64, shift: int32): int32 {
	return ((pixel >> (shift as int64)) & 255) as int32;
}

function clamp01(v: float64): float64 { return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v); }

// The column's filter on one straight channel.
function graded(column: int32, v: float64): float64 {
	if (column == 0) { return clamp01(v * 1.4); }
	if (column == 1) { return clamp01(v * 0.5 + 0.25); }
	return v;
}

let checked: int32 = 0;
let wrong: int32 = 0;

// A region of straight colour (r, g, b) at coverage a over the dark clear, in the column's filter.
function region(column: int32, x0: int32, y0: int32, x1: int32, y1: int32,
	r: float64, g: float64, b: float64, a: float64): void {
	const want: float64[] = [graded(column, r) * a * 255.0, graded(column, g) * a * 255.0,
		graded(column, b) * a * 255.0];
	for (let y: int32 = y0 + MARGIN; y < y1 - MARGIN; y++) {
		for (let x: int32 = x0 + MARGIN; x < x1 - MARGIN; x++) {
			const got: int64 = voidCapturePixel(0, x, y);
			const have: int32[] = [channel(got, 24), channel(got, 16), channel(got, 8)];
			checked++;
			let off: boolean = false;
			for (let c: int32 = 0; c < 3; c++) {
				const d: float64 = (have[c] as float64) - want[c];
				if (d > TOLERANCE || d < -TOLERANCE) { off = true; }
			}
			if (off) {
				if (wrong < 8) {
					console.log(`  column ${column} pixel ${x},${y}: got ${have[0]},${have[1]},` +
						`${have[2]} want ${want[0]},${want[1]},${want[2]}`);
				}
				wrong++;
			}
		}
	}
}

function judge(): void {
	const side: int32 = SIDE as int32;
	const shift: int32 = SHIFT as int32;
	const top: int32 = TOP as int32;
	for (let column: int32 = 0; column < 3; column++) {
		const x: int32 = COLUMNS[column] as int32;
		region(column, x, top, x + side, top + shift, 0.6, 0.0, 0.0, 0.5);
		region(column, x + side, top + shift, x + shift + side, top + shift + side,
			0.0, 0.0, 0.6, 0.5);
		region(column, x + shift, top + shift, x + side, top + side,
			0.2, 0.0, 0.4, 0.75);
	}
	console.log(`MEASURED ${checked} pixels judged, ${wrong} off`);
	if (wrong > 0) { fail(`${wrong} pixels differ from the filtered composite`); }
}

function frame(): void {
	if (stage == 0) { scene = build(); }
	const s = scene;
	if (s === null) { return; }
	s.presentAt(1.0);
	if (stage == 1) {
		if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
		if (voidCaptureWidth(0) != WIDTH || voidCaptureHeight(0) != HEIGHT) {
			fail("capture size differs from the window");
		}
		judge();
		console.log("PASS colorMatrixFilter");
		voidCaptureExit(0);
		return;
	}
	stage++;
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
