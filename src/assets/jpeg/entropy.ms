import { INT_MAX, get8 } from "../stbCommon";
import { DEZIGZAG, FAST_BITS, FAST_SIZE, Huffman, JpegDecoder } from "./decoder";

const BMASK: readonly uint32[] = [
	0, 1, 3, 7, 15, 31, 63, 127, 255, 511, 1023, 2047, 4095, 8191, 16383, 32767, 65535,
];
const JBIAS: readonly int32[] = [
	0, -1, -3, -7, -15, -31, -63, -127, -255, -511, -1023, -2047, -4095, -8191, -16383, -32767,
];

// (short) of an int.
@inline
export function wrapShort(value: int32): int32 {
	return ((value & 0xFFFF) ^ 0x8000) - 0x8000;
}

function addintsValid(a: int32, b: int32): boolean {
	if ((a >= 0) != (b >= 0)) { return true; }
	if (a < 0 && b < 0) { return (a as int64) >= -2147483648 - (b as int64); }
	return (a as int64) <= INT_MAX - (b as int64);
}

function mul2shortsValid(a: int32, b: int32): boolean {
	if (b == 0 || b == -1) { return true; }
	if ((a >= 0) == (b >= 0)) { return a <= 32767 / b; }
	if (b < 0) { return a <= -32768 / b; }
	return a >= -32768 / b;
}

function lrot(value: uint32, count: int32): uint32 {
	return (value << (count as uint32)) | (value >> (((32 - count) & 31) as uint32));
}

export function buildHuffman(this h: Huffman, count: int32[]): Result<void, string> {
	let k: int32 = 0;
	for (let i: int32 = 0; i < 16; i++) {
		for (let j: int32 = 0; j < count[i]; j++) {
			h.size[k] = (i + 1) as uint8;
			k++;
			if (k >= 257) { return Result.err("bad size list"); }
		}
	}
	h.size[k] = 0;

	let code: uint32 = 0;
	k = 0;
	let j: int32 = 0;
	for (j = 1; j <= 16; j++) {
		h.delta[j] = k - (code as int32);
		if ((h.size[k] as int32) == j) {
			while ((h.size[k] as int32) == j) {
				h.code[k] = (code & 0xFFFF) as uint16;
				k++;
				code++;
			}
			if (code - 1 >= ((1 as uint32) << (j as uint32))) {
				return Result.err("bad code lengths");
			}
		}
		h.maxcode[j] = code << ((16 - j) as uint32);
		code = code << 1;
	}
	h.maxcode[j] = 0xFFFFFFFF;

	for (let i: int32 = 0; i < FAST_SIZE; i++) { h.fast[i] = 255; }
	for (let i: int32 = 0; i < k; i++) {
		const s = h.size[i] as int32;
		if (s <= FAST_BITS) {
			const c = (h.code[i] as int32) << (FAST_BITS - s);
			const m = 1 << (FAST_BITS - s);
			for (let n: int32 = 0; n < m; n++) { h.fast[c + n] = i as uint8; }
		}
	}
	return Result.ok(null);
}

// A table that decodes both magnitude and value of small ACs in one go.
export function buildFastAc(fastAc: int32[], base: int32, h: Huffman): void {
	for (let i: int32 = 0; i < FAST_SIZE; i++) {
		const fast = h.fast[i] as int32;
		fastAc[base + i] = 0;
		if (fast < 255) {
			const rs = h.values[fast] as int32;
			const run = (rs >> 4) & 15;
			const magbits = rs & 15;
			const len = h.size[fast] as int32;
			if (magbits != 0 && len + magbits <= FAST_BITS) {
				let k = ((i << len) & (FAST_SIZE - 1)) >> (FAST_BITS - magbits);
				const m = 1 << (magbits - 1);
				if (k < m) { k += 1 - (1 << magbits); }
				if (k >= -128 && k <= 127) {
					fastAc[base + i] = (k * 256) + (run * 16) + (len + magbits);
				}
			}
		}
	}
}

export function growBuffer(this j: JpegDecoder): void {
	do {
		const b: uint32 = j.nomore ? 0 : (j.get8() as uint32);
		if (b == 0xFF) {
			let c = j.get8();
			while (c == 0xFF) { c = j.get8(); }
			if (c != 0) {
				j.marker = c;
				j.nomore = true;
				return;
			}
		}
		if (b != 0) { j.codeBuffer = j.codeBuffer | (b << ((24 - j.codeBits) as uint32)); }
		j.codeBits += 8;
	} while (j.codeBits <= 24);
}

// The bits a code of at most FAST_BITS starts with.
@inline
function peekFast(this j: JpegDecoder): int32 {
	return ((j.codeBuffer >> ((32 - FAST_BITS) as uint32)) & ((FAST_SIZE - 1) as uint32)) as int32;
}

@inline
function drop(this j: JpegDecoder, n: int32): void {
	j.codeBuffer = j.codeBuffer << (n as uint32);
	j.codeBits -= n;
}

// A Huffman value from the bitstream, -1 on a code that is not in the table.
function huffDecode(this j: JpegDecoder, h: Huffman): int32 {
	if (j.codeBits < 16) { j.growBuffer(); }
	let c = j.peekFast();
	let k = h.fast[c] as int32;
	if (k < 255) {
		const s = h.size[k] as int32;
		if (s > j.codeBits) { return -1; }
		j.drop(s);
		return h.values[k] as int32;
	}
	const temp: uint32 = j.codeBuffer >> 16;
	k = FAST_BITS + 1;
	while (temp >= h.maxcode[k]) { k++; }
	if (k == 17) {
		j.codeBits -= 16;
		return -1;
	}
	if (k > j.codeBits) { return -1; }
	c = (((j.codeBuffer >> ((32 - k) as uint32)) & BMASK[k]) as int32) + h.delta[k];
	if (c < 0 || c >= 256) { return -1; }
	j.drop(k);
	return h.values[c] as int32;
}

// JPEG 'receive' and 'extend' in one, since baseline always extends everything it receives.
function extendReceive(this j: JpegDecoder, n: int32): int32 {
	if (j.codeBits < n) { j.growBuffer(); }
	if (j.codeBits < n) { return 0; }
	const sgn = (j.codeBuffer >> 31) as int32;
	let k: uint32 = lrot(j.codeBuffer, n);
	j.codeBuffer = k & ~BMASK[n];
	k = k & BMASK[n];
	j.codeBits -= n;
	return (k as int32) + (JBIAS[n] & (sgn - 1));
}

function getBits(this j: JpegDecoder, n: int32): int32 {
	if (j.codeBits < n) { j.growBuffer(); }
	if (j.codeBits < n) { return 0; }
	const k: uint32 = lrot(j.codeBuffer, n);
	j.codeBuffer = k & ~BMASK[n];
	j.codeBits -= n;
	return (k & BMASK[n]) as int32;
}

function getBit(this j: JpegDecoder): boolean {
	if (j.codeBits < 1) { j.growBuffer(); }
	if (j.codeBits < 1) { return false; }
	const k = j.codeBuffer;
	j.codeBuffer = j.codeBuffer << 1;
	j.codeBits--;
	return (k & 0x80000000) != 0;
}

export enum BlockError {
	BadCode,
	BadDelta,
	MergedDcAc,
}

export function reason(this error: BlockError): string {
	return match (error) {
		BlockError.BadCode => "bad huffman code",
		BlockError.BadDelta => "bad delta",
		BlockError.MergedDcAc => "can't merge dc and ac",
	};
}

// One 64-entry block into data at dataOff, dequantized and de-zigzagged.
export function decodeBlock(
	this j: JpegDecoder, data: int32[], dataOff: int32, hdc: Huffman, hac: Huffman, fac: int32,
	b: int32, dq: int32,
): Result<void, BlockError> {
	if (j.codeBits < 16) { j.growBuffer(); }
	const t = j.huffDecode(hdc);
	if (t < 0 || t > 15) { return Result.err(BlockError.BadCode); }

	for (let i: int32 = 0; i < 64; i++) { data[dataOff + i] = 0; }

	const diff = t != 0 ? j.extendReceive(t) : 0;
	const comp = j.comps[b];
	if (!addintsValid(comp.dcPred, diff)) { return Result.err(BlockError.BadDelta); }
	const dc = comp.dcPred + diff;
	comp.dcPred = dc;
	if (!mul2shortsValid(dc, j.dequant[dq])) { return Result.err(BlockError.MergedDcAc); }
	data[dataOff] = wrapShort(dc * j.dequant[dq]);

	let k: int32 = 1;
	do {
		if (j.codeBits < 16) { j.growBuffer(); }
		const c = j.peekFast();
		let r = j.fastAc[fac + c];
		if (r != 0) {
			k += (r >> 4) & 15;
			const s = r & 15;
			if (s > j.codeBits) { return Result.err(BlockError.BadCode); }
			j.drop(s);
			const zig = DEZIGZAG[k];
			k++;
			data[dataOff + zig] = wrapShort((r >> 8) * j.dequant[dq + zig]);
		} else {
			const rs = j.huffDecode(hac);
			if (rs < 0) { return Result.err(BlockError.BadCode); }
			const s = rs & 15;
			r = rs >> 4;
			if (s == 0) {
				if (rs != 0xF0) { break; }
				k += 16;
			} else {
				k += r;
				const zig = DEZIGZAG[k];
				k++;
				data[dataOff + zig] = wrapShort(j.extendReceive(s) * j.dequant[dq + zig]);
			}
		}
	} while (k < 64);
	return Result.ok(null);
}

export function decodeBlockProgDc(
	this j: JpegDecoder, data: int32[], dataOff: int32, hdc: Huffman, b: int32,
): Result<void, BlockError> {
	if (j.specEnd != 0) { return Result.err(BlockError.MergedDcAc); }

	if (j.codeBits < 16) { j.growBuffer(); }

	if (j.succHigh == 0) {
		for (let i: int32 = 0; i < 64; i++) { data[dataOff + i] = 0; }
		const t = j.huffDecode(hdc);
		if (t < 0 || t > 15) { return Result.err(BlockError.MergedDcAc); }
		const diff = t != 0 ? j.extendReceive(t) : 0;

		const comp = j.comps[b];
		if (!addintsValid(comp.dcPred, diff)) { return Result.err(BlockError.BadDelta); }
		const dc = comp.dcPred + diff;
		comp.dcPred = dc;
		if (!mul2shortsValid(dc, 1 << j.succLow)) { return Result.err(BlockError.MergedDcAc); }
		data[dataOff] = wrapShort(dc * (1 << j.succLow));
	} else {
		if (j.getBit()) { data[dataOff] = wrapShort(data[dataOff] + (1 << j.succLow)); }
	}
	return Result.ok(null);
}

// Adds or subtracts one refinement bit to a nonzero coefficient that does not yet carry it.
function refine(this j: JpegDecoder, data: int32[], at: int32, bit: int32): void {
	if (j.getBit()) {
		if ((data[at] & bit) == 0) {
			if (data[at] > 0) {
				data[at] = wrapShort(data[at] + bit);
			} else {
				data[at] = wrapShort(data[at] - bit);
			}
		}
	}
}

function decodeAcFirst(
	this j: JpegDecoder, data: int32[], dataOff: int32, hac: Huffman, fac: int32,
): Result<void, BlockError> {
	const shift = j.succLow;

	if (j.eobRun != 0) {
		j.eobRun--;
		return Result.ok(null);
	}

	let k = j.specStart;
	do {
		if (j.codeBits < 16) { j.growBuffer(); }
		const c = j.peekFast();
		let r = j.fastAc[fac + c];
		if (r != 0) {
			k += (r >> 4) & 15;
			const s = r & 15;
			if (s > j.codeBits) { return Result.err(BlockError.BadCode); }
			j.drop(s);
			const zig = DEZIGZAG[k];
			k++;
			data[dataOff + zig] = wrapShort((r >> 8) * (1 << shift));
		} else {
			const rs = j.huffDecode(hac);
			if (rs < 0) { return Result.err(BlockError.BadCode); }
			const s = rs & 15;
			r = rs >> 4;
			if (s == 0) {
				if (r < 15) {
					j.eobRun = 1 << r;
					if (r != 0) { j.eobRun += j.getBits(r); }
					j.eobRun--;
					break;
				}
				k += 16;
			} else {
				k += r;
				const zig = DEZIGZAG[k];
				k++;
				data[dataOff + zig] = wrapShort(j.extendReceive(s) * (1 << shift));
			}
		}
	} while (k <= j.specEnd);
	return Result.ok(null);
}

function decodeAcRefined(
	this j: JpegDecoder, data: int32[], dataOff: int32, hac: Huffman,
): Result<void, BlockError> {
	const bit = 1 << j.succLow;

	if (j.eobRun != 0) {
		j.eobRun--;
		for (let k = j.specStart; k <= j.specEnd; k++) {
			const at = dataOff + DEZIGZAG[k];
			if (data[at] != 0) { j.refine(data, at, bit); }
		}
	} else {
		let k = j.specStart;
		do {
			let s: int32;
			let r: int32;
			const rs = j.huffDecode(hac);
			if (rs < 0) { return Result.err(BlockError.BadCode); }
			s = rs & 15;
			r = rs >> 4;
			if (s == 0) {
				if (r < 15) {
					j.eobRun = (1 << r) - 1;
					if (r != 0) { j.eobRun += j.getBits(r); }
					r = 64;
				}
			} else {
				if (s != 1) { return Result.err(BlockError.BadCode); }
				if (j.getBit()) {
					s = bit;
				} else {
					s = -bit;
				}
			}

			while (k <= j.specEnd) {
				const at = dataOff + DEZIGZAG[k];
				k++;
				if (data[at] != 0) {
					j.refine(data, at, bit);
				} else {
					if (r == 0) {
						data[at] = wrapShort(s);
						break;
					}
					r--;
				}
			}
		} while (k <= j.specEnd);
	}
	return Result.ok(null);
}

export function decodeBlockProgAc(
	this j: JpegDecoder, data: int32[], dataOff: int32, hac: Huffman, fac: int32,
): Result<void, BlockError> {
	if (j.specStart == 0) { return Result.err(BlockError.MergedDcAc); }
	return j.succHigh == 0
		? j.decodeAcFirst(data, dataOff, hac, fac)
		: j.decodeAcRefined(data, dataOff, hac);
}
