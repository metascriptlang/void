// msc run -d:voidCpu -d:voidWatch tests/cpu/watchHost.ms : plays the SwiftUI shell and writes what
// it would show to out/watchHost-<step>.ppm.
import { writeFileBytes } from "std/fs";
import { Buffer } from "std/core/buffer";
import { doorReadScreen } from "../../src/gpu/doorGpu";
import { startWatchList } from "../../src/examples/watchList";

@include("../../src/platform/watchos/watchProducer.h");
extern function voidWatchInit(width: int32, height: int32, scale: float32): void;
extern function voidWatchFrame(seconds: float64): boolean;
extern function voidWatchPointer(phase: int32, x: float32, y: float32): void;
extern function voidWatchCrown(delta: float32): void;

const WIDTH: int32 = 416;
const HEIGHT: int32 = 496;

function save(step: string): void {
	const pixels: uint8[] = new Array(WIDTH * HEIGHT * 4);
	doorReadScreen(pixels);
	const head = `P6\n${WIDTH} ${HEIGHT}\n255\n`;
	const bytes = Buffer.alloc(head.length + WIDTH * HEIGHT * 3);
	for (let i = 0; i < head.length; i++) { bytes.writeUInt8(head.charCodeAt(i), i); }
	for (let p = 0; p < WIDTH * HEIGHT; p++) {
		for (let c = 0; c < 3; c++) {
			bytes.writeUInt8(pixels[p * 4 + c], head.length + p * 3 + c);
		}
	}
	const written = writeFileBytes(`out/watchHost-${step}.ppm`, bytes);
	if (!written.ok) { console.log("cannot write the picture"); }
}

function step(name: string): void {
	const started = Date.now();
	const first = voidWatchFrame(0.0);
	const took = Date.now() - started;
	const again = voidWatchFrame(0.0);
	console.log(`${name}: changed ${first}, then ${again}, ${took} ms`);
	save(name);
}

startWatchList();
voidWatchInit(WIDTH, HEIGHT, 2.0);
step("start");
voidWatchPointer(0, 200.0, 300.0);
voidWatchPointer(1, 200.0, 240.0);
voidWatchPointer(1, 200.0, 180.0);
voidWatchPointer(2, 200.0, 180.0);
step("dragged");
voidWatchPointer(0, 200.0, 220.0);
voidWatchPointer(2, 200.0, 220.0);
step("tapped");
voidWatchCrown(-60.0);
step("crown");
