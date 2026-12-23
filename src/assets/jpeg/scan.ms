import { FAST_SIZE, JpegDecoder, MARKER_NONE } from "./decoder";
import {
	BlockError, decodeBlock, decodeBlockProgAc, decodeBlockProgDc, growBuffer, wrapShort,
} from "./entropy";
import { idctBlock } from "./idct";

export function isRestart(x: int32): boolean {
	return x >= 0xD0 && x <= 0xD7;
}

// After a restart interval, reset the entropy decoder and the dc prediction.
function jpegReset(this j: JpegDecoder): void {
	j.codeBits = 0;
	j.codeBuffer = 0;
	j.nomore = false;
	j.comps[0].dcPred = 0;
	j.comps[1].dcPred = 0;
	j.comps[2].dcPred = 0;
	j.comps[3].dcPred = 0;
	j.marker = MARKER_NONE;
	j.todo = j.restartInterval != 0 ? j.restartInterval : 0x7FFFFFFF;
	j.eobRun = 0;
}

// Counts one MCU down; true when decoding stops here, the interval's end not being a restart.
function mcuDone(this j: JpegDecoder): boolean {
	j.todo--;
	if (j.todo <= 0) {
		if (j.codeBits < 24) { j.growBuffer(); }
		if (!isRestart(j.marker)) { return true; }
		j.jpegReset();
	}
	return false;
}

// One block of component `n`, `bx` blocks along and `by` down: into its samples, or for a
// progressive picture into its coefficients. A scan of several components holds no AC.
function decodeComponentBlock(
	this j: JpegDecoder, n: int32, bx: int32, by: int32,
): Result<void, BlockError> {
	const comp = j.comps[n];
	const ha = comp.ha;
	if (!j.progressive) {
		const data = j.block;
		try j.decodeBlock(
			data, 0, j.huffDc[comp.hd], j.huffAc[ha], ha * FAST_SIZE, n, comp.tq * 64,
		);
		j.idctBlock(comp.data, comp.w2 * by * 8 + bx * 8, comp.w2, data, 0);
		return Result.ok(null);
	}
	const at = 64 * (bx + by * comp.coeffW);
	return j.specStart == 0 || j.scanN > 1
		? j.decodeBlockProgDc(comp.coeff, at, j.huffDc[comp.hd], n)
		: j.decodeBlockProgAc(comp.coeff, at, j.huffAc[ha], ha * FAST_SIZE);
}

// The blocks of every component of the scan in one MCU.
function decodeMcu(this j: JpegDecoder, x: int32, y: int32): Result<void, BlockError> {
	for (let k: int32 = 0; k < j.scanN; k++) {
		const n = j.order[k];
		const comp = j.comps[n];
		for (let cy: int32 = 0; cy < comp.v; cy++) {
			for (let cx: int32 = 0; cx < comp.h; cx++) {
				try j.decodeComponentBlock(n, x * comp.h + cx, y * comp.v + cy);
			}
		}
	}
	return Result.ok(null);
}

// A scan of one component goes block by block, without the padding that whole MCUs have.
export function parseEntropyCodedData(this j: JpegDecoder): Result<void, BlockError> {
	j.jpegReset();
	const one = j.scanN == 1;
	const n = j.order[0];
	const across = one ? (j.comps[n].x + 7) >> 3 : j.imgMcuX;
	const down = one ? (j.comps[n].y + 7) >> 3 : j.imgMcuY;
	for (let y: int32 = 0; y < down; y++) {
		for (let x: int32 = 0; x < across; x++) {
			if (one) {
				try j.decodeComponentBlock(n, x, y);
			} else {
				try j.decodeMcu(x, y);
			}
			if (j.mcuDone()) { return Result.ok(null); }
		}
	}
	return Result.ok(null);
}

// The progressive coefficients, dequantized and inverse transformed.
export function jpegFinish(this j: JpegDecoder): void {
	if (!j.progressive) { return; }
	for (let n: int32 = 0; n < j.imgN; n++) {
		const comp = j.comps[n];
		const w = (comp.x + 7) >> 3;
		const h = (comp.y + 7) >> 3;
		for (let y: int32 = 0; y < h; y++) {
			for (let x: int32 = 0; x < w; x++) {
				const at = 64 * (x + y * comp.coeffW);
				for (let i: int32 = 0; i < 64; i++) {
					comp.coeff[at + i] = wrapShort(comp.coeff[at + i] * j.dequant[comp.tq * 64 + i]);
				}
				j.idctBlock(comp.data, comp.w2 * y * 8 + x * 8, comp.w2, comp.coeff, at);
			}
		}
	}
}
