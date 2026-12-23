// Void Asset — the PNG decoder: stb_image.h's PNG path (zlib inflate, chunk reader, filters,
// Adam7, palettes, 1/2/4/8/16-bit depths, tRNS, the req_comp conversion), alike on every target.

import {
	INT_MAX, StbContext, computeY, get16be, get32be, get8, mad2Valid, mad3Valid, skip, zeros16,
	zeros32, zeros8,
} from "./stbCommon";

export struct PngImage {
	width: int32;
	height: int32;
	channels: int32;
	pixels: Vec<uint8>;
}

const ZFAST_BITS: int32 = 9;
const ZFAST_SIZE: int32 = 512;
const ZFAST_MASK: uint32 = 511;
const ZNSYMS: int32 = 288;
const UINT_MAX: int64 = 4294967295;

const CHUNK_CGBI: uint32 = 0x43674249;
const CHUNK_IHDR: uint32 = 0x49484452;
const CHUNK_PLTE: uint32 = 0x504C5445;
const CHUNK_TRNS: uint32 = 0x74524E53;
const CHUNK_IDAT: uint32 = 0x49444154;
const CHUNK_IEND: uint32 = 0x49454E44;

const ZLENGTH_BASE: readonly int32[] = [
	3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
	131, 163, 195, 227, 258, 0, 0,
];
const ZLENGTH_EXTRA: readonly int32[] = [
	0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0, 0, 0,
];
const ZDIST_BASE: readonly int32[] = [
	1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537,
	2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577, 0, 0,
];
const ZDIST_EXTRA: readonly int32[] = [
	0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13,
	13,
];
const LENGTH_DEZIGZAG: readonly int32[] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];
const DEPTH_SCALE: readonly int32[] = [0, 0xff, 0x55, 0, 0x11, 0, 0, 0, 0x01];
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

enum Chunk {
	Next,
	Done,
}

function untilNul(text: string): string {
	const end = text.indexOf("\0");
	return end < 0 ? text : text.slice(0, end);
}

function bitReverse(value: int32, bits: int32): int32 {
	let n = value;
	n = ((n & 0xAAAA) >> 1) | ((n & 0x5555) << 1);
	n = ((n & 0xCCCC) >> 2) | ((n & 0x3333) << 2);
	n = ((n & 0xF0F0) >> 4) | ((n & 0x0F0F) << 4);
	n = ((n & 0xFF00) >> 8) | ((n & 0x00FF) << 8);
	return n >> (16 - bits);
}

class ZHuffman {
	fast: uint16[ZFAST_SIZE] = [];
	firstcode: uint16[16] = [];
	maxcode: int32[17] = [];
	firstsymbol: uint16[16] = [];
	size: uint8[ZNSYMS] = [];
	value: uint16[ZNSYMS] = [];
}

function buildHuffman(
	this z: ZHuffman, sizelist: uint8[], offset: int32, num: int32,
): Result<void, string> {
	const nextCode: int32[] = zeros32(16);
	const sizes: int32[] = zeros32(17);
	for (let i: int32 = 0; i < (1 << ZFAST_BITS); i++) { z.fast[i] = 0; }
	for (let i: int32 = 0; i < num; i++) { sizes[sizelist[offset + i] as int32]++; }
	sizes[0] = 0;
	for (let i: int32 = 1; i < 16; i++) {
		if (sizes[i] > (1 << i)) { return Result.err("bad sizes"); }
	}
	let code: int32 = 0;
	let k: int32 = 0;
	for (let i: int32 = 1; i < 16; i++) {
		nextCode[i] = code;
		z.firstcode[i] = (code & 0xFFFF) as uint16;
		z.firstsymbol[i] = k as uint16;
		code = code + sizes[i];
		if (sizes[i] != 0 && code - 1 >= (1 << i)) { return Result.err("bad codelengths"); }
		z.maxcode[i] = code << (16 - i);
		code = code << 1;
		k += sizes[i];
	}
	z.maxcode[16] = 0x10000;
	for (let i: int32 = 0; i < num; i++) {
		const s = sizelist[offset + i] as int32;
		if (s == 0) { continue; }
		const c = nextCode[s] - (z.firstcode[s] as int32) + (z.firstsymbol[s] as int32);
		const fastValue = ((s << 9) | i) as uint16;
		z.size[c] = s as uint8;
		z.value[c] = i as uint16;
		if (s <= ZFAST_BITS) {
			let j = bitReverse(nextCode[s], s);
			while (j < (1 << ZFAST_BITS)) {
				z.fast[j] = fastValue;
				j += 1 << s;
			}
		}
		nextCode[s]++;
	}
	return Result.ok(null);
}

class ZBuf {
	input: uint8[] = [];
	zbuffer: int32 = 0;
	zbufferEnd: int32 = 0;
	numBits: int32 = 0;
	hitZeofOnce: boolean = false;
	codeBuffer: uint32 = 0;
	zout: uint8[] = [];
	zoutPos: int32 = 0;
	zoutEnd: int32 = 0;
	zoutMost: int64 = INT_MAX;
	zLength: ZHuffman = new ZHuffman();
	zDistance: ZHuffman = new ZHuffman();
}

@inline
function zeof(this z: ZBuf): boolean {
	return z.zbuffer >= z.zbufferEnd;
}

@inline
function zget8(this z: ZBuf): uint8 {
	if (z.zeof()) { return 0; }
	const value = z.input[z.zbuffer];
	z.zbuffer++;
	return value;
}

function fillBits(this z: ZBuf): void {
	while (true) {
		const shift = (z.numBits & 31) as uint32;
		if (z.codeBuffer >= ((1 as uint32) << shift)) {
			z.zbuffer = z.zbufferEnd;
			return;
		}
		z.codeBuffer = z.codeBuffer | ((z.zget8() as uint32) << shift);
		z.numBits += 8;
		if (z.numBits > 24) { return; }
	}
}

@inline
function zreceive(this z: ZBuf, n: int32): int32 {
	if (z.numBits < n) { z.fillBits(); }
	const k = z.codeBuffer & (((1 as uint32) << (n as uint32)) - 1);
	z.codeBuffer = z.codeBuffer >> (n as uint32);
	z.numBits -= n;
	return k as int32;
}

function huffmanDecodeSlow(this a: ZBuf, z: ZHuffman): int32 {
	const k = bitReverse((a.codeBuffer & 0xFFFF) as int32, 16);
	let s: int32 = ZFAST_BITS + 1;
	while (k >= z.maxcode[s]) { s++; }
	if (s >= 16) { return -1; }
	const b = (k >> (16 - s)) - (z.firstcode[s] as int32) + (z.firstsymbol[s] as int32);
	if (b < 0 || b >= ZNSYMS) { return -1; }
	if ((z.size[b] as int32) != s) { return -1; }
	a.codeBuffer = a.codeBuffer >> (s as uint32);
	a.numBits -= s;
	return z.value[b] as int32;
}

@inline
function huffmanDecode(this a: ZBuf, z: ZHuffman): int32 {
	if (a.numBits < 16) {
		if (a.zeof()) {
			if (!a.hitZeofOnce) {
				a.hitZeofOnce = true;
				a.numBits += 16;
			} else {
				return -1;
			}
		} else {
			a.fillBits();
		}
	}
	const b = z.fast[(a.codeBuffer & ZFAST_MASK) as int32] as int32;
	if (b != 0) {
		const s = b >> 9;
		a.codeBuffer = a.codeBuffer >> (s as uint32);
		a.numBits -= s;
		return b & 511;
	}
	return a.huffmanDecodeSlow(z);
}

function zexpand(this z: ZBuf, n: int32): Result<void, string> {
	const cur = z.zoutPos as int64;
	let limit = z.zoutEnd as int64;
	if (UINT_MAX - cur < (n as int64)) { return Result.err("outofmem"); }
	if (cur + (n as int64) > z.zoutMost) { return Result.err("output limit"); }
	while (cur + (n as int64) > limit) {
		if (limit > UINT_MAX / 2) { return Result.err("outofmem"); }
		limit *= 2;
	}
	limit = Math.min(limit, z.zoutMost);
	if (limit > INT_MAX) { return Result.err("outofmem"); }
	const grown: uint8[] = new Array<uint8>(limit as int32);
	const kept: Readonly<Span<uint8>> = z.zout[0..z.zoutPos];
	const into: Span<uint8> = grown[0..z.zoutPos];
	for (let i: int32 = 0; i < z.zoutPos; i++) { into[i] = kept[i]; }
	z.zout = grown;
	z.zoutEnd = limit as int32;
	return Result.ok(null);
}

function parseHuffmanBlock(this a: ZBuf): Result<void, string> {
	let pos = a.zoutPos;
	while (true) {
		let z = a.huffmanDecode(a.zLength);
		if (z < 256) {
			if (z < 0) { return Result.err("bad huffman code"); }
			if (pos >= a.zoutEnd) {
				a.zoutPos = pos;
				try a.zexpand(1);
			}
			const zout: Span<uint8> = a.zout;
			zout[pos] = z as uint8;
			pos++;
		} else {
			if (z == 256) {
				a.zoutPos = pos;
				if (a.hitZeofOnce && a.numBits < 16) { return Result.err("unexpected end"); }
				return Result.ok(null);
			}
			if (z >= 286) { return Result.err("bad huffman code"); }
			z -= 257;
			let len = ZLENGTH_BASE[z];
			if (ZLENGTH_EXTRA[z] != 0) { len += a.zreceive(ZLENGTH_EXTRA[z]); }
			z = a.huffmanDecode(a.zDistance);
			if (z < 0 || z >= 30) { return Result.err("bad huffman code"); }
			let dist = ZDIST_BASE[z];
			if (ZDIST_EXTRA[z] != 0) { dist += a.zreceive(ZDIST_EXTRA[z]); }
			if (pos < dist) { return Result.err("bad dist"); }
			if (len > a.zoutEnd - pos) {
				a.zoutPos = pos;
				try a.zexpand(len);
			}
			const run: Span<uint8> = a.zout[pos - dist..pos + len];
			if (dist == 1) {
				const v = run[0];
				for (let i: int32 = 1; i <= len; i++) { run[i] = v; }
			} else {
				for (let i: int32 = 0; i < len; i++) { run[dist + i] = run[i]; }
			}
			pos += len;
		}
	}
}

function computeHuffmanCodes(this a: ZBuf): Result<void, string> {
	const hlit = a.zreceive(5) + 257;
	const hdist = a.zreceive(5) + 1;
	const hclen = a.zreceive(4) + 4;
	const ntot = hlit + hdist;
	const codelengthSizes: uint8[] = zeros8(19);
	for (let i: int32 = 0; i < hclen; i++) {
		const s = a.zreceive(3);
		codelengthSizes[LENGTH_DEZIGZAG[i]] = s as uint8;
	}
	const zCodelength = new ZHuffman();
	try zCodelength.buildHuffman(codelengthSizes, 0, 19);
	const lencodes: uint8[] = zeros8(286 + 32 + 137);
	let n: int32 = 0;
	while (n < ntot) {
		let c = a.huffmanDecode(zCodelength);
		if (c < 0 || c >= 19) { return Result.err("bad codelengths"); }
		if (c < 16) {
			lencodes[n] = c as uint8;
			n++;
		} else {
			let fill: uint8 = 0;
			if (c == 16) {
				c = a.zreceive(2) + 3;
				if (n == 0) { return Result.err("bad codelengths"); }
				fill = lencodes[n - 1];
			} else if (c == 17) {
				c = a.zreceive(3) + 3;
			} else if (c == 18) {
				c = a.zreceive(7) + 11;
			} else {
				return Result.err("bad codelengths");
			}
			if (ntot - n < c) { return Result.err("bad codelengths"); }
			for (let i: int32 = 0; i < c; i++) { lencodes[n + i] = fill; }
			n += c;
		}
	}
	if (n != ntot) { return Result.err("bad codelengths"); }
	try a.zLength.buildHuffman(lencodes, 0, hlit);
	try a.zDistance.buildHuffman(lencodes, hlit, hdist);
	return Result.ok(null);
}

function parseUncompressedBlock(this a: ZBuf): Result<void, string> {
	const header: uint8[] = zeros8(4);
	if ((a.numBits & 7) != 0) { a.zreceive(a.numBits & 7); }
	let k: int32 = 0;
	while (a.numBits > 0) {
		header[k] = (a.codeBuffer & 255) as uint8;
		k++;
		a.codeBuffer = a.codeBuffer >> 8;
		a.numBits -= 8;
	}
	if (a.numBits < 0) { return Result.err("zlib corrupt"); }
	while (k < 4) {
		header[k] = a.zget8();
		k++;
	}
	const len = (header[1] as int32) * 256 + (header[0] as int32);
	const nlen = (header[3] as int32) * 256 + (header[2] as int32);
	if (nlen != (len ^ 0xffff)) { return Result.err("zlib corrupt"); }
	if (a.zbuffer + len > a.zbufferEnd) { return Result.err("read past buffer"); }
	if (a.zoutPos + len > a.zoutEnd) { try a.zexpand(len); }
	for (let i: int32 = 0; i < len; i++) { a.zout[a.zoutPos + i] = a.input[a.zbuffer + i]; }
	a.zbuffer += len;
	a.zoutPos += len;
	return Result.ok(null);
}

function parseZlibHeader(this a: ZBuf): Result<void, string> {
	const cmf = a.zget8() as int32;
	const cm = cmf & 15;
	const flg = a.zget8() as int32;
	if (a.zeof()) { return Result.err("bad zlib header"); }
	if ((cmf * 256 + flg) % 31 != 0) { return Result.err("bad zlib header"); }
	if ((flg & 32) != 0) { return Result.err("no preset dict"); }
	if (cm != 8) { return Result.err("bad compression"); }
	return Result.ok(null);
}

function fixedLengthSizes(): uint8[] {
	const sizes: uint8[] = zeros8(ZNSYMS);
	for (let i: int32 = 0; i < ZNSYMS; i++) {
		sizes[i] = (i <= 143 ? 8 : i <= 255 ? 9 : i <= 279 ? 7 : 8) as uint8;
	}
	return sizes;
}

function fixedDistanceSizes(): uint8[] {
	const sizes: uint8[] = zeros8(32);
	for (let i: int32 = 0; i < 32; i++) { sizes[i] = 5; }
	return sizes;
}

function parseZlib(this a: ZBuf, parseHeader: boolean): Result<void, string> {
	if (parseHeader) { try a.parseZlibHeader(); }
	a.numBits = 0;
	a.codeBuffer = 0;
	a.hitZeofOnce = false;
	let final: int32 = 0;
	do {
		final = a.zreceive(1);
		const blockType = a.zreceive(2);
		if (blockType == 0) {
			try a.parseUncompressedBlock();
		} else if (blockType == 3) {
			return Result.err("invalid block type");
		} else {
			if (blockType == 1) {
				try a.zLength.buildHuffman(fixedLengthSizes(), 0, ZNSYMS);
				try a.zDistance.buildHuffman(fixedDistanceSizes(), 0, 32);
			} else {
				try a.computeHuffmanCodes();
			}
			try a.parseHuffmanBlock();
		}
	} while (final == 0);
	return Result.ok(null);
}

export struct ZlibOutput {
	bytes: uint8[];
	length: int32;
}

// stbi_zlib_decode_malloc_guesssize_headerflag over the first inputLength bytes of input:
// bytes holds the stream's output in its first length bytes. A stream of more than `most` bytes fails
// before it is held.
export function zlibDecode(
	input: uint8[], inputLength: int32, initialSize: int32, parseHeader: boolean, most: int64 = INT_MAX,
): Result<ZlibOutput, string> {
	const z = new ZBuf();
	z.zoutMost = most;
	z.input = input;
	z.zbufferEnd = inputLength;
	z.zout = new Array<uint8>(initialSize);
	z.zoutEnd = initialSize;
	try z.parseZlib(parseHeader);
	return Result.ok({ bytes: z.zout, length: z.zoutPos });
}

class PngDecoder extends StbContext {
	maxSide: int32;
	imgX: int32 = 0;
	imgY: int32 = 0;
	imgN: int32 = 0;
	imgOutN: int32 = 0;
	depth: int32 = 0;
	color: int32 = 0;
	interlace: int32 = 0;
	first: boolean = true;
	isIphone: boolean = false;
	headerOnly: boolean = false;
	palette: uint8[] = zeros8(1024);
	palLen: int32 = 0;
	palImgN: int32 = 0;
	hasTrans: boolean = false;
	tc: uint8[] = zeros8(3);
	tc16: uint16[] = zeros16(3);
	idata: uint8[] = [];
	ioff: int32 = 0;
	expanded: uint8[] = [];
	expandedLen: int32 = 0;
	out: Vec<uint8> = [];
	out16: Vec<uint16> = [];

	constructor(bytes: Readonly<Span<uint8>>, maxSide: int32) {
		super(bytes);
		this.maxSide = maxSide;
	}
}

function skipCrc(this d: PngDecoder): void {
	d.get32be();
}

function checkPngHeader(this d: PngDecoder): Result<void, string> {
	const signature: int32[] = [137, 80, 78, 71, 13, 10, 26, 10];
	for (let i: int32 = 0; i < 8; i++) {
		if (d.get8() != signature[i]) { return Result.err("bad png sig"); }
	}
	return Result.ok(null);
}

function paeth(a: int32, b: int32, c: int32): int32 {
	const thresh = c * 3 - (a + b);
	const lo = a < b ? a : b;
	const hi = a < b ? b : a;
	const t0 = hi <= thresh ? lo : c;
	return thresh <= lo ? hi : t0;
}

// A row back from its steps from the texel `step` bytes to the left, the one above or both.
function unfilterRow(
	filter: Filter, row: Span<uint8>, prior: Readonly<Span<uint8>>, raw: Readonly<Span<uint8>>,
	step: int32,
): void {
	const count = row.length;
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
		for (let i: int32 = 0; i < x * imgN; i++) { out[i] = row[i]; }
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
			unpackSamples(row, out, x * imgN, depth, scale);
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

function createPngImage(this d: PngDecoder, outN: int32): Result<void, string> {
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

// The one colour tRNS names is clear, and every other of a grey picture is opaque.
function computeTransparency<T>(
	out: Span<T>, clear: Readonly<Span<T>>, outN: int32, opaque: T,
): void {
	if (outN == 2) {
		for (let p: int32 = 0; p + 1 < out.length; p += 2) {
			out[p + 1] = out[p] == clear[0] ? (0 as T) : opaque;
		}
	} else {
		for (let p: int32 = 0; p + 3 < out.length; p += 4) {
			if (out[p] == clear[0] && out[p + 1] == clear[1] && out[p + 2] == clear[2]) {
				out[p + 3] = 0 as T;
			}
		}
	}
}

function expandPngPalette(this d: PngDecoder, palImgN: int32): Result<void, string> {
	const pixelCount = d.imgX * d.imgY;
	if (!mad2Valid(pixelCount, palImgN, 0)) { return Result.err("outofmem"); }
	let expanded: Vec<uint8> = new Array<uint8>(pixelCount * palImgN);
	let p: int32 = 0;
	for (let i: int32 = 0; i < pixelCount; i++) {
		const n = (d.out[i] as int32) * 4;
		expanded[p] = d.palette[n];
		expanded[p + 1] = d.palette[n + 1];
		expanded[p + 2] = d.palette[n + 2];
		if (palImgN == 4) { expanded[p + 3] = d.palette[n + 3]; }
		p += palImgN;
	}
	d.out = move expanded;
	return Result.ok(null);
}

function chunkCgbi(this d: PngDecoder, length: uint32): Result<Chunk, string> {
	d.isIphone = true;
	d.skip(length as int64);
	return Result.ok(Chunk.Next);
}

function chunkIhdr(this d: PngDecoder, length: uint32): Result<Chunk, string> {
	if (!d.first) { return Result.err("multiple IHDR"); }
	d.first = false;
	if (length != 13) { return Result.err("bad IHDR len"); }
	const width = d.get32be();
	const height = d.get32be();
	const limit = d.maxSide as uint32;
	if (height > limit) { return Result.err("too large"); }
	if (width > limit) { return Result.err("too large"); }
	d.imgX = width as int32;
	d.imgY = height as int32;
	d.depth = d.get8();
	if (d.depth != 1 && d.depth != 2 && d.depth != 4 && d.depth != 8 && d.depth != 16) {
		return Result.err("1/2/4/8/16-bit only");
	}
	d.color = d.get8();
	if (d.color > 6) { return Result.err("bad ctype"); }
	if (d.color == 3 && d.depth == 16) { return Result.err("bad ctype"); }
	if (d.color == 3) {
		d.palImgN = 3;
	} else if ((d.color & 1) != 0) {
		return Result.err("bad ctype");
	}
	if (d.get8() != 0) { return Result.err("bad comp method"); }
	if (d.get8() != 0) { return Result.err("bad filter method"); }
	d.interlace = d.get8();
	if (d.interlace > 1) { return Result.err("bad interlace method"); }
	if (d.imgX == 0 || d.imgY == 0) { return Result.err("0-pixel image"); }
	if (d.palImgN == 0) {
		d.imgN = ((d.color & 2) != 0 ? 3 : 1) + ((d.color & 4) != 0 ? 1 : 0);
		if ((1 << 30) / d.imgX / d.imgN < d.imgY) { return Result.err("too large"); }
	} else {
		d.imgN = 1;
		if ((1 << 30) / d.imgX / 4 < d.imgY) { return Result.err("too large"); }
	}
	return Result.ok(Chunk.Next);
}

function chunkPlte(this d: PngDecoder, length: uint32): Result<Chunk, string> {
	if (d.first) { return Result.err("first not IHDR"); }
	if (length > 256 * 3) { return Result.err("invalid PLTE"); }
	d.palLen = (length / 3) as int32;
	if ((d.palLen as uint32) * 3 != length) { return Result.err("invalid PLTE"); }
	for (let i: int32 = 0; i < d.palLen; i++) {
		d.palette[i * 4] = d.get8() as uint8;
		d.palette[i * 4 + 1] = d.get8() as uint8;
		d.palette[i * 4 + 2] = d.get8() as uint8;
		d.palette[i * 4 + 3] = 255;
	}
	return Result.ok(Chunk.Next);
}

function chunkTrns(this d: PngDecoder, length: uint32): Result<Chunk, string> {
	if (d.first) { return Result.err("first not IHDR"); }
	if (d.ioff > 0) { return Result.err("tRNS after IDAT"); }
	if (d.palImgN != 0) {
		if (d.headerOnly) {
			d.imgN = 4;
			return Result.ok(Chunk.Done);
		}
		if (d.palLen == 0) { return Result.err("tRNS before PLTE"); }
		if (length > (d.palLen as uint32)) { return Result.err("bad tRNS len"); }
		d.palImgN = 4;
		for (let i: int32 = 0; i < (length as int32); i++) {
			d.palette[i * 4 + 3] = d.get8() as uint8;
		}
	} else {
		if ((d.imgN & 1) == 0) { return Result.err("tRNS with alpha"); }
		if (length != ((d.imgN * 2) as uint32)) { return Result.err("bad tRNS len"); }
		d.hasTrans = true;
		if (d.headerOnly) {
			d.imgN++;
			return Result.ok(Chunk.Done);
		}
		for (let k: int32 = 0; k < d.imgN && k < 3; k++) {
			if (d.depth == 16) {
				d.tc16[k] = d.get16be() as uint16;
			} else {
				d.tc[k] = (((d.get16be() & 255) * DEPTH_SCALE[d.depth]) & 255) as uint8;
			}
		}
	}
	return Result.ok(Chunk.Next);
}

function chunkIdat(this d: PngDecoder, length: uint32): Result<Chunk, string> {
	if (d.first) { return Result.err("first not IHDR"); }
	if (d.palImgN != 0 && d.palLen == 0) { return Result.err("no PLTE"); }
	if (d.headerOnly) {
		if (d.palImgN != 0) { d.imgN = d.palImgN; }
		return Result.ok(Chunk.Done);
	}
	if (length > ((1 as uint32) << 30)) { return Result.err("IDAT size limit"); }
	if ((d.ioff as int64) + (length as int64) > INT_MAX) { return Result.err(""); }
	const count = length as int32;
	if (d.pos + (count as int64) > (d.bytes.length as int64)) { return Result.err("outofdata"); }
	if (d.ioff + count > d.idata.length) {
		let limit: int64 = d.idata.length == 0 ? (count > 4096 ? count : 4096) : d.idata.length;
		while ((d.ioff + count) as int64 > limit) { limit *= 2; }
		const grown: uint8[] = new Array<uint8>((limit > INT_MAX ? INT_MAX : limit) as int32);
		const kept: Readonly<Span<uint8>> = d.idata[0..d.ioff];
		const keptInto: Span<uint8> = grown[0..d.ioff];
		for (let i: int32 = 0; i < d.ioff; i++) { keptInto[i] = kept[i]; }
		d.idata = grown;
	}
	const from: Readonly<Span<uint8>> = d.bytes[(d.pos as int32)..(d.pos as int32) + count];
	const into: Span<uint8> = d.idata[d.ioff..d.ioff + count];
	for (let i: int32 = 0; i < count; i++) { into[i] = from[i]; }
	d.pos += count as int64;
	d.ioff += count;
	return Result.ok(Chunk.Next);
}

function chunkIend(this d: PngDecoder, reqComp: int32): Result<Chunk, string> {
	if (d.first) { return Result.err("first not IHDR"); }
	if (d.headerOnly) { return Result.ok(Chunk.Done); }
	if (d.ioff == 0) { return Result.err("no IDAT"); }
	const bytesPerLine = ((d.imgX as int64) * (d.depth as int64) + 7) / 8;
	const guess = bytesPerLine * (d.imgY as int64) * (d.imgN as int64) + (d.imgY as int64);
	if (guess > INT_MAX) { return Result.err(""); }
	const inflated = try zlibDecode(d.idata, d.ioff, guess as int32, !d.isIphone);
	d.expanded = inflated.bytes;
	d.expandedLen = inflated.length;
	d.idata = [];
	if ((reqComp == d.imgN + 1 && reqComp != 3 && d.palImgN == 0) || d.hasTrans) {
		d.imgOutN = d.imgN + 1;
	} else {
		d.imgOutN = d.imgN;
	}
	try d.createPngImage(d.imgOutN);
	if (d.hasTrans) {
		if (d.depth == 16) {
			computeTransparency<uint16>(d.out16, d.tc16, d.imgOutN, 0xffff);
		} else {
			computeTransparency<uint8>(d.out, d.tc, d.imgOutN, 255);
		}
	}
	if (d.palImgN != 0) {
		d.imgN = d.palImgN;
		d.imgOutN = d.palImgN;
		if (reqComp >= 3) { d.imgOutN = reqComp; }
		try d.expandPngPalette(d.imgOutN);
	} else if (d.hasTrans) {
		d.imgN++;
	}
	d.expanded = [];
	return Result.ok(Chunk.Done);
}

function chunkOther(this d: PngDecoder, chunkType: uint32, length: uint32): Result<Chunk, string> {
	if (d.first) { return Result.err("first not IHDR"); }
	if ((chunkType & ((1 as uint32) << 29)) == 0) {
		let name = "";
		for (let i: int32 = 0; i < 4; i++) {
			name += String.fromCharCode(((chunkType >> ((24 - 8 * i) as uint32)) & 255) as int32);
		}
		return Result.err(untilNul(name + " PNG chunk not known"));
	}
	d.skip(length as int64);
	return Result.ok(Chunk.Next);
}

function readChunk(
	this d: PngDecoder, chunkType: uint32, length: uint32, reqComp: int32,
): Result<Chunk, string> {
	return match (chunkType) {
		CHUNK_CGBI => d.chunkCgbi(length),
		CHUNK_IHDR => d.chunkIhdr(length),
		CHUNK_PLTE => d.chunkPlte(length),
		CHUNK_TRNS => d.chunkTrns(length),
		CHUNK_IDAT => d.chunkIdat(length),
		CHUNK_IEND => d.chunkIend(reqComp),
		_ => d.chunkOther(chunkType, length),
	};
}

function parsePngFile(this d: PngDecoder, reqComp: int32): Result<void, string> {
	try d.checkPngHeader();
	while (true) {
		const length = d.get32be();
		const chunkType = d.get32be();
		const step = try d.readChunk(chunkType, length, reqComp);
		if (step == Chunk.Done) { return Result.ok(null); }
		d.skipCrc();
	}
}

// Texels of imgN channels as texels of reqComp: grey is repeated or weighed out of the colour, and
// alpha is the file's own or opaque.
function convertFormat<T>(
	data: Readonly<Span<T>>, imgN: int32, reqComp: int32, count: int32, opaque: T,
): Vec<T> {
	let good: Vec<T> = new Array<T>(reqComp * count);
	const grey = imgN < 3;
	const hasAlpha = (imgN & 1) == 0;
	let src: int32 = 0;
	let dest: int32 = 0;
	for (let i: int32 = 0; i < count; i++) {
		if (reqComp >= 3) {
			good[dest] = data[src];
			good[dest + 1] = data[grey ? src : src + 1];
			good[dest + 2] = data[grey ? src : src + 2];
		} else {
			good[dest] = grey
				? data[src]
				: computeY(data[src] as int32, data[src + 1] as int32, data[src + 2] as int32) as T;
		}
		if ((reqComp & 1) == 0) {
			good[dest + reqComp - 1] = hasAlpha ? data[src + imgN - 1] : opaque;
		}
		src += imgN;
		dest += reqComp;
	}
	return move good;
}

function highBytes(samples: Readonly<Span<uint16>>): Vec<uint8> {
	let reduced: Vec<uint8> = new Array<uint8>(samples.length);
	for (let i: int32 = 0; i < reduced.length; i++) {
		reduced[i] = ((samples[i] as int32) >> 8) as uint8;
	}
	return move reduced;
}

// stbi_load_from_memory for a PNG: channels is the file's, pixels hold reqComp channels per
// texel (the file's when reqComp is 0), 16-bit samples reduced to their high byte. maxSide is
// STBI_MAX_DIMENSIONS and at most 16384.
export function decodePng(
	bytes: Readonly<Span<uint8>>, reqComp: int32, maxSide: int32,
): Result<PngImage, string> {
	if (maxSide < 1 || maxSide > 16384) { throw new Error("png: maxSide must be 1 to 16384"); }
	const d = new PngDecoder(bytes, maxSide);
	if (!d.checkPngHeader().ok) { return Result.err("unknown image type"); }
	d.pos = 0;
	if (reqComp < 0 || reqComp > 4) { return Result.err("bad req_comp"); }
	try d.parsePngFile(reqComp);
	const convert = reqComp != 0 && reqComp != d.imgOutN;
	const count = d.imgX * d.imgY;
	let pixels: Vec<uint8>;
	if (d.depth == 16) {
		pixels = convert
			? highBytes(convertFormat<uint16>(d.out16, d.imgOutN, reqComp, count, 0xffff))
			: highBytes(d.out16);
	} else if (convert) {
		pixels = convertFormat<uint8>(d.out, d.imgOutN, reqComp, count, 255);
	} else {
		pixels = move d.out;
	}
	return Result.ok({ width: d.imgX, height: d.imgY, channels: d.imgN, pixels: pixels });
}

export struct PngInfo {
	width: int32;
	height: int32;
	channels: int32;
}

// stbi_info_from_memory for a PNG: the header scan, which reads on to the first IDAT to learn
// whether a tRNS adds an alpha channel. maxSide is STBI_MAX_DIMENSIONS.
export function pngInfo(bytes: Readonly<Span<uint8>>, maxSide: int32): Result<PngInfo, string> {
	const d = new PngDecoder(bytes, maxSide);
	d.headerOnly = true;
	try d.parsePngFile(0);
	return Result.ok({ width: d.imgX, height: d.imgY, channels: d.imgN });
}
