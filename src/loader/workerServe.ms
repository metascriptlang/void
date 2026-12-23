// A Worker's half of the jobs workers.ms sends: its program names its codecs with voidServe, and exports a
// voidWork that reads what was asked and answers it.

import { WireWriter } from "./wire";
import { voidAnswer, voidAskedSize, voidAskedTake, voidGive } from "./workerServe.h";

// As a page's own (host/gpu.wms): emscripten's 64 KB would overflow into the heap without a trap.
@passL("-sSTACK_SIZE=1048576");

export function askedPart(part: int32): Vec<uint8> {
	const size = voidAskedSize(part);
	let bytes: Vec<uint8> = new Array(size);
	if (size > 0) { voidAskedTake(part, bytes[0]); }
	return move bytes;
}

export function answerWriter(): WireWriter {
	return new WireWriter((from: Readonly<Ptr<uint8>>, size: int32): void => { voidGive(from[0], size); });
}

export function sendAnswer(out: WireWriter): void { voidAnswer(out.numbers[0], out.numbers.length as int32); }
