// A node with two coloured children drawn through perspective(1000px) rotateY(20deg) about its
// centre, judged pixel by pixel against the plane the CSS matrices put each pixel on, solved here
// in float64. Run on the Mac (Metal):
//   msc build tests/integration/perspectiveNode.ms --release --output=out/perspectiveNode.exe \
//     && out/perspectiveNode.exe
// A pixel within EDGE of an edge of the card or of the seam between the children is skipped,
// because it blends two colours; every other pixel holds its colour within TOLERANCE levels.

import { gfxSetup } from "../../src/host/gpu";
import { setup2d } from "../../src/void2d/draw";
import { Scene2D } from "../../src/void2d/node";
import { presentAt } from "../../src/void2d/scene";
import { Color, rgba } from "../../src/void2d/types";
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
const HEIGHT: int32 = 200;
const CARD_X: float64 = 60.0;
const CARD_Y: float64 = 40.0;
const CARD_W: float64 = 200.0;
const CARD_H: float64 = 120.0;
const DEPTH: float64 = 1000.0;
const ANGLE: float64 = 20.0 * Math.PI / 180.0;
const EDGE: float64 = 1.5;
const TOLERANCE: int32 = 2;
const DARK: Color = { r: 0.0, g: 0.0, b: 0.0, a: 1.0 };
const RED: Color = { r: 1.0, g: 0.0, b: 0.0, a: 1.0 };
const BLUE: Color = { r: 0.0, g: 0.0, b: 1.0, a: 1.0 };

function mul4(a: float64[], b: float64[]): float64[] {
	const out: float64[] = [];
	for (let col: int32 = 0; col < 4; col++) {
		for (let row: int32 = 0; row < 4; row++) {
			let sum: float64 = 0.0;
			for (let k: int32 = 0; k < 4; k++) { sum += a[k * 4 + row] * b[col * 4 + k]; }
			out.push(sum);
		}
	}
	return out;
}

function translate(x: float64, y: float64): float64[] {
	return [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, x, y, 0.0, 1.0];
}

function tilt(): float64[] {
	const perspective: float64[] = [
		1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, -1.0 / DEPTH, 0.0, 0.0, 0.0, 1.0,
	];
	const c: float64 = Math.cos(ANGLE);
	const s: float64 = Math.sin(ANGLE);
	const rotateY: float64[] = [c, 0.0, -s, 0.0, 0.0, 1.0, 0.0, 0.0, s, 0.0, c, 0.0, 0.0, 0.0, 0.0, 1.0];
	return mul4(mul4(translate(CARD_W / 2.0, CARD_H / 2.0), mul4(perspective, rotateY)),
		translate(-CARD_W / 2.0, -CARD_H / 2.0));
}

let scene: Scene2D | null = null;
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL perspectiveNode: ${message}`);
	voidCaptureExit(1);
}

function build(): Scene2D {
	const s = Scene2D.create(DARK);
	const card = s.group().at(CARD_X as float32, CARD_Y as float32);
	card.addChild(s.rect((CARD_W / 2.0) as float32, CARD_H as float32, RED));
	card.addChild(s.rect((CARD_W / 2.0) as float32, CARD_H as float32, BLUE)
		.at((CARD_W / 2.0) as float32, 0.0));
	s.add(card);
	card.setTransform3d(tilt());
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

function absf(v: float64): float64 { return v < 0.0 ? -v : v; }

// The card point under screen point (x, y), from x - centre = cos(a) u / (1 + sin(a) u / d) and
// y - centre = v / (1 + sin(a) u / d), with the point at w <= 0 reported as outside.
function judge(): void {
	const cx: float64 = CARD_X + CARD_W / 2.0;
	const cy: float64 = CARD_Y + CARD_H / 2.0;
	const c: float64 = Math.cos(ANGLE);
	const s: float64 = Math.sin(ANGLE);
	let checked: int32 = 0;
	let wrong: int32 = 0;
	let redRows: int32 = 0;
	let blueRows: int32 = 0;
	for (let y: int32 = 0; y < HEIGHT; y++) {
		for (let x: int32 = 0; x < WIDTH; x++) {
			const dx: float64 = (x as float64) + 0.5 - cx;
			const dy: float64 = (y as float64) + 0.5 - cy;
			const u: float64 = dx / (c - dx * s / DEPTH);
			const w: float64 = 1.0 + s * u / DEPTH;
			const v: float64 = dy * w;
			const scale: float64 = 1.0 / w;
			const ex: float64 = (CARD_W / 2.0 - absf(u)) * scale * c;
			const ey: float64 = (CARD_H / 2.0 - absf(v)) * scale;
			const seam: float64 = absf(u) * scale * c;
			let want: Color = DARK;
			if (w > 0.0 && ex > EDGE && ey > EDGE && seam > EDGE) {
				want = u < 0.0 ? RED : BLUE;
			} else if (!(w > 0.0) || ex < -EDGE || ey < -EDGE) {
				want = DARK;
			} else {
				continue;
			}
			const got: int64 = voidCapturePixel(0, x, y);
			const r: int32 = channel(got, 24);
			const g: int32 = channel(got, 16);
			const b: int32 = channel(got, 8);
			const off: boolean = absf((r as float64) - want.r * 255.0) > (TOLERANCE as float64)
				|| absf((g as float64) - want.g * 255.0) > (TOLERANCE as float64)
				|| absf((b as float64) - want.b * 255.0) > (TOLERANCE as float64);
			checked++;
			if (off) {
				if (wrong < 8) {
					console.log(`  pixel ${x},${y}: got ${r},${g},${b} want ${want.r * 255.0},` +
						`${want.g * 255.0},${want.b * 255.0} (card u ${u} v ${v})`);
				}
				wrong++;
			}
			if (x == 64 && r > 128) { redRows++; }
			if (x == 248 && b > 128) { blueRows++; }
		}
	}
	console.log(`MEASURED ${checked} pixels judged, ${wrong} off; near edge ${redRows} rows, ` +
		`far edge ${blueRows} rows`);
	if (checked < WIDTH * HEIGHT / 2) { fail(`only ${checked} pixels were away from every edge`); }
	if (wrong > 0) { fail(`${wrong} pixels differ from the plane's colour`); }
	if (!(redRows > (CARD_H as int32) && blueRows < (CARD_H as int32))) {
		fail("the near edge is not taller than the card and the far edge shorter");
	}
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
		console.log("PASS perspectiveNode");
		voidCaptureExit(0);
		return;
	}
	stage++;
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
