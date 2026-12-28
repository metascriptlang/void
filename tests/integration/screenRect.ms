// A rectangle of the screen holds the bytes the whole read has there, read before the frame is committed.
import { gfxSetup } from "../../src/host/gpu";
import { commit, endPass } from "../../src/gpu/door";
import { doorReadScreen, doorReadScreenRect } from "../../src/gpu/doorGpu";
import { setup2d } from "../../src/void2d/draw";
import { Scene2D, rect, setPosition } from "../../src/void2d/node";
import { add, beginScreen, create, drawScreen, prepare } from "../../src/void2d/scene";
import { rgba } from "../../src/void2d/types";
import { voidCaptureEnvInt, voidCaptureExit } from "../capture/capture.h";
import { voidRunConfigured } from "../harness/window";

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const RED: int64 = 0xFF0000FF;
const BLUE: int64 = 0x0000FFFF;
const samples: int32 = voidCaptureEnvInt("VOID_SCREEN_RECT_SAMPLES", 1);
let scene: Scene2D | null = null;

function fail(message: string): void {
	console.log(`FAIL screen rect: ${message}`);
	voidCaptureExit(1);
}

function init(): void {
	gfxSetup();
	setup2d();
	const made = Scene2D.create(rgba(0.0, 0.0, 1.0, 1.0));
	made.add(made.rect(40.0, 30.0, rgba(1.0, 0.0, 0.0, 1.0)).setPosition(0.0, 0.0));
	scene = made;
}

function pixel(bytes: Vec<uint8>, at: int32): int64 {
	return ((bytes[at] as int64) << 24) | ((bytes[at + 1] as int64) << 16) |
		((bytes[at + 2] as int64) << 8) | (bytes[at + 3] as int64);
}

function expectSame(whole: Vec<uint8>, x: int32, y: int32, width: int32, height: int32): void {
	let part: Vec<uint8> = new Array(width * height * 4);
	if (doorReadScreenRect(x, y, width, height, part) != 1) { fail(`${width}x${height} at ${x},${y} refused`); }
	for (let row = 0; row < height; row++) {
		for (let byte = 0; byte < width * 4; byte++) {
			const there = whole[((y + row) * WIDTH + x) * 4 + byte];
			const here = part[row * width * 4 + byte];
			if (here != there) { fail(`${width}x${height} at ${x},${y}: row ${row} byte ${byte} is ${here}, not ${there}`); }
		}
	}
}

function expectRefused(x: int32, y: int32, width: int32, height: int32): void {
	let part: Vec<uint8> = new Array(16);
	if (doorReadScreenRect(x, y, width, height, part) != 0) { fail(`${width}x${height} at ${x},${y} was read`); }
}

function frame(): void {
	if (scene === null) { unreachable; }
	scene.prepare(WIDTH as float32, HEIGHT as float32, 1.0);
	scene.beginScreen();
	scene.drawScreen();
	endPass();
	let whole: Vec<uint8> = new Array(WIDTH * HEIGHT * 4);
	if (doorReadScreen(whole) != 1) { fail("the whole read was refused"); }
	const inside = pixel(whole, (10 * WIDTH + 10) * 4);
	const outside = pixel(whole, (100 * WIDTH + 10) * 4);
	if (inside != RED || outside != BLUE) { fail(`drew ${inside} and ${outside}, not red over blue`); }
	expectSame(whole, 33, 21, 13, 17);
	expectSame(whole, 0, 0, 1, 1);
	expectSame(whole, WIDTH - 5, HEIGHT - 3, 5, 3);
	expectRefused(-1, 0, 2, 2);
	expectRefused(0, -1, 2, 2);
	expectRefused(WIDTH - 1, 0, 2, 2);
	expectRefused(0, HEIGHT - 1, 2, 2);
	expectRefused(0x7FFFFFFF, 0, 2, 2);
	expectRefused(0, 0, 3, 2);
	commit();
	console.log(`PASS screen rect: the bytes of the whole read, ${samples} samples`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, samples, 0, init, frame);
