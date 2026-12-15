// A still one-colour picture drawn from its mask tile reads back as the mesh it replaces: the same
// shapes black on white once as masks and once as meshes, and a half-covered edge at exactly half,
// which the contrast text coverage takes would move.
import { gfxSetup } from "../../src/host/gpu";
import { setup2d } from "../../src/void2d/draw";
import { NodeRef, Scene2D, setPosition, setRotation } from "../../src/void2d/node";
import { add, present } from "../../src/void2d/scene";
import {
	Picture, PictureRecorder, Paint, StrokeCap, StrokeJoin, StrokeStyle, moveTo, lineTo, cubicTo, close, drawPath,
	finish, solid, solidLine,
} from "../../src/void2d/pictureData";
import { picture } from "../../src/void2d/picture";
import { FillRule } from "../../src/void2d/fillTessellator";
import { rgba } from "../../src/void2d/types";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureWritePng, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, samples: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 160;
const HEIGHT: int32 = 96;
const MESH_Y: int32 = 48;
// A turn too small to move a pixel, which sends the picture down its mesh path.
const HAIR: float32 = 0.000001;
const MEAN_BOUND: float64 = 2.0;
const WORST_BOUND: int32 = 48;

const scene: Scene2D = Scene2D.create(rgba(1.0, 1.0, 1.0, 1.0));
let frames: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL pictureMask: ${message}`);
	voidCaptureExit(1);
}

function search(): Picture {
	const r = PictureRecorder.create();
	const k: float32 = 0.5522847 * 8.0;
	r.moveTo(19.0, 11.0);
	r.cubicTo(19.0, 11.0 + k, 11.0 + k, 19.0, 11.0, 19.0);
	r.cubicTo(11.0 - k, 19.0, 3.0, 11.0 + k, 3.0, 11.0);
	r.cubicTo(3.0, 11.0 - k, 11.0 - k, 3.0, 11.0, 3.0);
	r.cubicTo(11.0 + k, 3.0, 19.0, 11.0 - k, 19.0, 11.0);
	r.close();
	r.moveTo(21.0, 21.0);
	r.lineTo(16.7, 16.7);
	r.drawPath(null, Paint.solid(rgba(0.0, 0.0, 0.0, 1.0)), FillRule.NonZero,
		{ ...StrokeStyle.solidLine(2.0), cap: StrokeCap.Round, join: StrokeJoin.Round });
	return r.finish();
}

function slab(alpha: float32): Picture {
	const r = PictureRecorder.create();
	r.moveTo(0.5, 0.0);
	r.lineTo(20.5, 0.0);
	r.lineTo(20.5, 20.0);
	r.lineTo(0.5, 20.0);
	r.close();
	r.drawPath(Paint.solid(rgba(0.0, 0.0, 0.0, alpha)), null, FillRule.NonZero, StrokeStyle.solidLine(1.0));
	return r.finish();
}

function pair(p: Picture, x: float32): void {
	const mask: NodeRef = scene.picture(p, 24.0, 24.0).setPosition(x, 8.0);
	const mesh: NodeRef = scene.picture(p, 24.0, 24.0).setPosition(x, 8.0 + (MESH_Y as float32));
	mesh.setRotation(HAIR);
	scene.add(mask);
	scene.add(mesh);
}

function init(): void {
	gfxSetup();
	setup2d();
	pair(search(), 8.0);
	pair(slab(1.0), 48.0);
	pair(slab(0.5), 88.0);
}

function red(x: int32, y: int32): int32 { return ((voidCapturePixel(0, x, y) >> 24) & 0xFF) as int32; }

function near(got: int32, want: int32): boolean { return got - want <= 2 && want - got <= 2; }

function judge(): void {
	let total: int32 = 0;
	let worst: int32 = 0;
	let ink: int32 = 0;
	for (let y: int32 = 0; y < MESH_Y; y++) {
		for (let x: int32 = 0; x < WIDTH; x++) {
			const a: int32 = red(x, y);
			let d: int32 = a - red(x, y + MESH_Y);
			if (d < 0) { d = -d; }
			total += d;
			if (a < 255) { ink += 1; }
			if (d > worst) { worst = d; }
		}
	}
	const mean: float64 = (total as float64) / (Math.max(ink, 1) as float64);
	console.log(`pictureMask: ${ink} inked pixels, mask against mesh mean ${mean.toFixed(2)} worst ${worst}; ` +
		`half edges ${red(48, 18)} ${red(88, 18)}, body ${red(60, 18)} ${red(100, 18)}`);
	if (ink < 900) { fail("the masks left too little ink"); }
	if (!near(red(48, 18), 128) || !near(red(60, 18), 0)) { fail("an opaque picture's half-covered edge is not half"); }
	if (!near(red(88, 18), 191) || !near(red(100, 18), 128)) { fail("a half-alpha picture's edge is not a quarter"); }
	if (mean > MEAN_BOUND || worst > WORST_BOUND) { fail("the mask differs from the mesh it replaces"); }
	console.log("PASS pictureMask: a picture's mask reads back as its mesh");
	voidCaptureExit(0);
}

function frame(): void {
	scene.present();
	frames += 1;
	if (frames < 3) { return; }
	if (voidCaptureBackend() == 0) {
		console.log("SKIP pictureMask: no readback backend");
		voidCaptureExit(3);
	}
	if (voidCaptureGrab(0) != 1) { fail("the capture failed"); }
	judge();
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
