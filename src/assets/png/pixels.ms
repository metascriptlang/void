import { mad2Valid, mad3Valid, zeros8 } from "../stbCommon";
import { DEPTH_SCALE, PngDecoder } from "./decoder";

const XORIG: readonly int32[] = [0, 4, 0, 2, 0, 1, 0];
const YORIG: readonly int32[] = [0, 0, 4, 0, 2, 0, 1];
const XSPC: readonly int32[] = [8, 8, 4, 4, 2, 2, 1];
const YSPC: readonly int32[] = [8, 8, 8, 4, 4, 2, 2];

enum Filter {
	None,
	Sub,
	Up,
	Avg,
	Paeth,
	AvgFirst,
}

// By the byte before a row; the first row of a pass has no row above it.
const FILTERS: readonly Filter[] = [Filter.None, Filter.Sub, Filter.Up, Filter.Avg, Filter.Paeth];
const FIRST_ROW_FILTERS: readonly Filter[] = [
	Filter.None, Filter.Sub, Filter.None, Filter.AvgFirst, Filter.Sub,
];

function paeth(a: int32, b: int32, c: int32): int32 {
	const thresh = c * 3 - (a + b);
	const lo = a < b ? a : b;
	const hi = a < b ? b : a;
	const t0 = hi <= thresh ? lo : c;
	return thresh <= lo ? hi : t0;
}

// A row back from its steps from the texel `step` bytes to the left, the one above or both.
function unfilterRow(
	filter: Filter, row: Span<uint8>, priorRow: Readonly<Span<uint8>>,
	rawRow: Readonly<Span<uint8>>, step: int32,
): void {
	const count = row.length;
	const prior: Readonly<Span<uint8>> = priorRow[0..count];
	const raw: Readonly<Span<uint8>> = rawRow[0..count];
	match (filter) {
		Filter.None => {
			for (let k: int32 = 0; k < count; k++) { row[k] = raw[k]; }
		},
		Filter.Sub => {
			for (let k: int32 = 0; k < step; k++) { row[k] = raw[k]; }
			for (let k: int32 = step; k < count; k++) {
				row[k] = (((raw[k] as int32) + (row[k - step] as int32)) & 255) as uint8;
			}
		},
		Filter.Up => {
			for (let k: int32 = 0; k < count; k++) {
				row[k] = (((raw[k] as int32) + (prior[k] as int32)) & 255) as uint8;
			}
		},
		Filter.Avg => {
			for (let k: int32 = 0; k < step; k++) {
				row[k] = (((raw[k] as int32) + ((prior[k] as int32) >> 1)) & 255) as uint8;
			}
			for (let k: int32 = step; k < count; k++) {
				const sum = (prior[k] as int32) + (row[k - step] as int32);
				row[k] = (((raw[k] as int32) + (sum >> 1)) & 255) as uint8;
			}
		},
		Filter.Paeth => {
			for (let k: int32 = 0; k < step; k++) {
				row[k] = (((raw[k] as int32) + (prior[k] as int32)) & 255) as uint8;
			}
			for (let k: int32 = step; k < count; k++) {
				const left = row[k - step] as int32;
				const p = paeth(left, prior[k] as int32, prior[k - step] as int32);
				row[k] = (((raw[k] as int32) + p) & 255) as uint8;
			}
		},
		Filter.AvgFirst => {
			for (let k: int32 = 0; k < step; k++) { row[k] = raw[k]; }
			for (let k: int32 = step; k < count; k++) {
				const half = (row[k - step] as int32) >> 1;
				row[k] = (((raw[k] as int32) + half) & 255) as uint8;
			}
		},
	};
}

// Samples of 1, 2 or 4 bits, the first in the top of its byte.
@inline
function unpackSamples(
	packed: Readonly<Span<uint8>>, out: Span<uint8>, count: int32, depth: int32, scale: int32,
): void {
	const inByte: int32 = 8 / depth - 1;
	const top: int32 = 8 - depth;
	let at: int32 = 0;
	let byte: int32 = 0;
	for (let i: int32 = 0; i < count; i++) {
		if ((i & inByte) == 0) {
			byte = packed[at] as int32;
			at++;
		}
		out[i] = (scale * (byte >> top)) as uint8;
		byte = (byte << depth) & 255;
	}
}

// From the last texel back, since the row grows in its own place.
function alphaExpand8InPlace(row: Span<uint8>, x: int32, imgN: int32): void {
	if (imgN == 1) {
		for (let i: int32 = x - 1; i >= 0; i--) {
			row[i * 2 + 1] = 255;
			row[i * 2] = row[i];
		}
	} else {
		for (let i: int32 = x - 1; i >= 0; i--) {
			row[i * 4 + 3] = 255;
			row[i * 4 + 2] = row[i * 3 + 2];
			row[i * 4 + 1] = row[i * 3 + 1];
			row[i * 4] = row[i * 3];
		}
	}
}

// A row of bytes, each texel opaque when the output has a channel more.
function copyRow8(
	row: Readonly<Span<uint8>>, out: Span<uint8>, x: int32, imgN: int32, outN: int32,
): void {
	if (imgN == outN) {
		const count = out.length;
		const from: Readonly<Span<uint8>> = row[0..count];
		for (let i: int32 = 0; i < count; i++) { out[i] = from[i]; }
	} else if (imgN == 1) {
		for (let i: int32 = 0; i < x; i++) {
			out[i * 2] = row[i];
			out[i * 2 + 1] = 255;
		}
	} else {
		for (let i: int32 = 0; i < x; i++) {
			out[i * 4] = row[i * 3];
			out[i * 4 + 1] = row[i * 3 + 1];
			out[i * 4 + 2] = row[i * 3 + 2];
			out[i * 4 + 3] = 255;
		}
	}
}

// The same of samples of two bytes, the high one first.
function copyRow16(
	row: Readonly<Span<uint8>>, out: Span<uint16>, x: int32, imgN: int32, outN: int32,
): void {
	let from: int32 = 0;
	let to: int32 = 0;
	for (let i: int32 = 0; i < x; i++) {
		for (let c: int32 = 0; c < imgN; c++) {
			out[to + c] = (((row[from] as int32) << 8) | (row[from + 1] as int32)) as uint16;
			from += 2;
		}
		if (outN > imgN) { out[to + imgN] = 0xffff; }
		to += outN;
	}
}

function createPngImageRaw(
	this d: PngDecoder, raw: uint8[], rawStart: int32, rawLen: int64, outN: int32, x: int32,
	y: int32,
): Result<void, string> {
	const bytes: int32 = d.depth == 16 ? 2 : 1;
	const imgN = d.imgN;
	const depth = d.depth;
	if (!mad3Valid(x, y, outN * bytes, 0)) { return Result.err("outofmem"); }
	const pixelCount = x * y * outN;
	if (depth == 16) {
		d.out16 = new Array<uint16>(pixelCount);
	} else {
		d.out = new Array<uint8>(pixelCount);
	}
	if (!mad3Valid(imgN, x, depth, 7)) { return Result.err("too large"); }
	const imgWidthBytes = (imgN * x * depth + 7) >> 3;
	if (!mad2Valid(imgWidthBytes, y, imgWidthBytes)) { return Result.err("too large"); }
	const imgLen = ((imgWidthBytes + 1) as int64) * (y as int64);
	if (rawLen < imgLen) { return Result.err("not enough pixels"); }
	const filterBuf: uint8[] = zeros8(imgWidthBytes * 2);
	const filterBytes = depth < 8 ? 1 : imgN * bytes;
	const scale: int32 = depth < 8 && d.color == 0 ? DEPTH_SCALE[depth] : 1;
	const outRow = x * outN;
	let rp: int32 = rawStart;
	for (let j: int32 = 0; j < y; j++) {
		const cur: int32 = (j & 1) * imgWidthBytes;
		const prior: int32 = ((j + 1) & 1) * imgWidthBytes;
		const dest: int32 = outRow * j;
		const filter = raw[rp] as int32;
		rp++;
		if (filter > 4) { return Result.err("invalid filter"); }
		const row: Span<uint8> = filterBuf[cur..cur + imgWidthBytes];
		unfilterRow(
			j == 0 ? FIRST_ROW_FILTERS[filter] : FILTERS[filter], row,
			filterBuf[prior..prior + imgWidthBytes], raw[rp..rp + imgWidthBytes], filterBytes,
		);
		rp += imgWidthBytes;
		if (depth == 16) {
			copyRow16(row, d.out16[dest..dest + outRow], x, imgN, outN);
			continue;
		}
		const out: Span<uint8> = d.out[dest..dest + outRow];
		if (depth == 8) {
			copyRow8(row, out, x, imgN, outN);
		} else {
			// clang folds the shifts of the inlined loop only for a constant depth: keep one call a depth.
			match (depth) {
				1 => unpackSamples(row, out, x * imgN, 1, scale),
				2 => unpackSamples(row, out, x * imgN, 2, scale),
				_ => unpackSamples(row, out, x * imgN, 4, scale),
			}
			if (imgN != outN) { alphaExpand8InPlace(out, x, imgN); }
		}
	}
	return Result.ok(null);
}

// The texels of pass `p` of Adam7 into their places in the whole picture.
function placePass<T>(
	pass: Readonly<Span<T>>, whole: Span<T>, p: int32, x: int32, y: int32, width: int32,
	outN: int32,
): void {
	for (let j: int32 = 0; j < y; j++) {
		for (let i: int32 = 0; i < x; i++) {
			const outY = j * YSPC[p] + YORIG[p];
			const outX = i * XSPC[p] + XORIG[p];
			const to = (outY * width + outX) * outN;
			const from = (j * x + i) * outN;
			for (let c: int32 = 0; c < outN; c++) { whole[to + c] = pass[from + c]; }
		}
	}
}

export function createPngImage(this d: PngDecoder, outN: int32): Result<void, string> {
	if (d.interlace == 0) {
		return d.createPngImageRaw(d.expanded, 0, (d.expandedLen as int64), outN, d.imgX, d.imgY);
	}
	const wide = d.depth == 16;
	if (!mad3Valid(d.imgX, d.imgY, outN * (wide ? 2 : 1), 0)) { return Result.err("outofmem"); }
	const finalCount = d.imgX * d.imgY * outN;
	let final8: Vec<uint8> = new Array<uint8>(wide ? 0 : finalCount);
	let final16: Vec<uint16> = new Array<uint16>(wide ? finalCount : 0);
	let dataStart: int32 = 0;
	let dataLen: int64 = (d.expandedLen as int64);
	for (let p: int32 = 0; p < 7; p++) {
		const x = (d.imgX - XORIG[p] + XSPC[p] - 1) / XSPC[p];
		const y = (d.imgY - YORIG[p] + YSPC[p] - 1) / YSPC[p];
		if (x == 0 || y == 0) { continue; }
		const imgLen = (((d.imgN * x * d.depth + 7) >> 3) + 1) * y;
		try d.createPngImageRaw(d.expanded, dataStart, dataLen, outN, x, y);
		if (wide) {
			placePass<uint16>(d.out16, final16, p, x, y, d.imgX, outN);
		} else {
			placePass<uint8>(d.out, final8, p, x, y, d.imgX, outN);
		}
		dataStart += imgLen;
		dataLen -= imgLen as int64;
	}
	if (wide) {
		d.out16 = move final16;
	} else {
		d.out = move final8;
	}
	return Result.ok(null);
}
