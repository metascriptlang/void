// Void Asset — stb_image.h's zlib decoder: a ZLIB or DEFLATE stream that is whole in memory. The
// checksum is passed over, as there.

import { INT_MAX, zeros32, zeros8 } from "./stbCommon";

const ZFAST_BITS: int32 = 9;
const ZFAST_SIZE: int32 = 512;
const ZFAST_MASK: uint32 = 511;
const ZNSYMS: int32 = 288;
const UINT_MAX: int64 = 4294967295;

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

function bitReverse(value: int32, bits: int32): int32 {
	let n = value;
	n = ((n & 0xAAAA) >> 1) | ((n & 0x5555) << 1);
	n = ((n & 0xCCCC) >> 2) | ((n & 0x3333) << 2);
	n = ((n & 0xF0F0) >> 4) | ((n & 0x0F0F) << 4);
	n = ((n & 0xFF00) >> 8) | ((n & 0x00FF) << 8);
	return n >> (16 - bits);
}

enum InflateError {
	BadSizes,
	BadCodeLengths,
	OutOfMemory,
	OutputLimit,
	BadCode,
	UnexpectedEnd,
	BadDistance,
	Corrupt,
	PastBuffer,
	BadHeader,
	PresetDictionary,
	BadCompression,
	BadBlockType,
}

function reason(this error: InflateError): string {
	return match (error) {
		InflateError.BadSizes => "bad sizes",
		InflateError.BadCodeLengths => "bad codelengths",
		InflateError.OutOfMemory => "outofmem",
		InflateError.OutputLimit => "output limit",
		InflateError.BadCode => "bad huffman code",
		InflateError.UnexpectedEnd => "unexpected end",
		InflateError.BadDistance => "bad dist",
		InflateError.Corrupt => "zlib corrupt",
		InflateError.PastBuffer => "read past buffer",
		InflateError.BadHeader => "bad zlib header",
		InflateError.PresetDictionary => "no preset dict",
		InflateError.BadCompression => "bad compression",
		InflateError.BadBlockType => "invalid block type",
	};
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
): Result<void, InflateError> {
	const nextCode: int32[] = zeros32(16);
	const sizes: int32[] = zeros32(17);
	for (let i: int32 = 0; i < (1 << ZFAST_BITS); i++) { z.fast[i] = 0; }
	for (let i: int32 = 0; i < num; i++) { sizes[sizelist[offset + i] as int32]++; }
	sizes[0] = 0;
	for (let i: int32 = 1; i < 16; i++) {
		if (sizes[i] > (1 << i)) { return Result.err(InflateError.BadSizes); }
	}
	let code: int32 = 0;
	let k: int32 = 0;
	for (let i: int32 = 1; i < 16; i++) {
		nextCode[i] = code;
		z.firstcode[i] = (code & 0xFFFF) as uint16;
		z.firstsymbol[i] = k as uint16;
		code = code + sizes[i];
		if (sizes[i] != 0 && code - 1 >= (1 << i)) { return Result.err(InflateError.BadCodeLengths); }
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

function zexpand(this z: ZBuf, n: int32): Result<void, InflateError> {
	const cur = z.zoutPos as int64;
	let limit = z.zoutEnd as int64;
	if (UINT_MAX - cur < (n as int64)) { return Result.err(InflateError.OutOfMemory); }
	if (cur + (n as int64) > z.zoutMost) { return Result.err(InflateError.OutputLimit); }
	while (cur + (n as int64) > limit) {
		if (limit > UINT_MAX / 2) { return Result.err(InflateError.OutOfMemory); }
		limit *= 2;
	}
	limit = Math.min(limit, z.zoutMost);
	if (limit > INT_MAX) { return Result.err(InflateError.OutOfMemory); }
	const grown: uint8[] = new Array<uint8>(limit as int32);
	const kept: Readonly<Span<uint8>> = z.zout[0..z.zoutPos];
	const into: Span<uint8> = grown[0..z.zoutPos];
	for (let i: int32 = 0; i < z.zoutPos; i++) { into[i] = kept[i]; }
	z.zout = grown;
	z.zoutEnd = limit as int32;
	return Result.ok(null);
}

function parseHuffmanBlock(this a: ZBuf): Result<void, InflateError> {
	let pos = a.zoutPos;
	while (true) {
		let z = a.huffmanDecode(a.zLength);
		if (z < 256) {
			if (z < 0) { return Result.err(InflateError.BadCode); }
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
				if (a.hitZeofOnce && a.numBits < 16) { return Result.err(InflateError.UnexpectedEnd); }
				return Result.ok(null);
			}
			if (z >= 286) { return Result.err(InflateError.BadCode); }
			z -= 257;
			let len = ZLENGTH_BASE[z];
			if (ZLENGTH_EXTRA[z] != 0) { len += a.zreceive(ZLENGTH_EXTRA[z]); }
			z = a.huffmanDecode(a.zDistance);
			if (z < 0 || z >= 30) { return Result.err(InflateError.BadCode); }
			let dist = ZDIST_BASE[z];
			if (ZDIST_EXTRA[z] != 0) { dist += a.zreceive(ZDIST_EXTRA[z]); }
			if (pos < dist) { return Result.err(InflateError.BadDistance); }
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

function computeHuffmanCodes(this a: ZBuf): Result<void, InflateError> {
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
		if (c < 0 || c >= 19) { return Result.err(InflateError.BadCodeLengths); }
		if (c < 16) {
			lencodes[n] = c as uint8;
			n++;
		} else {
			let fill: uint8 = 0;
			if (c == 16) {
				c = a.zreceive(2) + 3;
				if (n == 0) { return Result.err(InflateError.BadCodeLengths); }
				fill = lencodes[n - 1];
			} else if (c == 17) {
				c = a.zreceive(3) + 3;
			} else if (c == 18) {
				c = a.zreceive(7) + 11;
			} else {
				return Result.err(InflateError.BadCodeLengths);
			}
			if (ntot - n < c) { return Result.err(InflateError.BadCodeLengths); }
			for (let i: int32 = 0; i < c; i++) { lencodes[n + i] = fill; }
			n += c;
		}
	}
	if (n != ntot) { return Result.err(InflateError.BadCodeLengths); }
	try a.zLength.buildHuffman(lencodes, 0, hlit);
	try a.zDistance.buildHuffman(lencodes, hlit, hdist);
	return Result.ok(null);
}

function parseUncompressedBlock(this a: ZBuf): Result<void, InflateError> {
	const header: uint8[] = zeros8(4);
	if ((a.numBits & 7) != 0) { a.zreceive(a.numBits & 7); }
	let k: int32 = 0;
	while (a.numBits > 0) {
		header[k] = (a.codeBuffer & 255) as uint8;
		k++;
		a.codeBuffer = a.codeBuffer >> 8;
		a.numBits -= 8;
	}
	if (a.numBits < 0) { return Result.err(InflateError.Corrupt); }
	while (k < 4) {
		header[k] = a.zget8();
		k++;
	}
	const len = (header[1] as int32) * 256 + (header[0] as int32);
	const nlen = (header[3] as int32) * 256 + (header[2] as int32);
	if (nlen != (len ^ 0xffff)) { return Result.err(InflateError.Corrupt); }
	if (a.zbuffer + len > a.zbufferEnd) { return Result.err(InflateError.PastBuffer); }
	if (a.zoutPos + len > a.zoutEnd) { try a.zexpand(len); }
	for (let i: int32 = 0; i < len; i++) { a.zout[a.zoutPos + i] = a.input[a.zbuffer + i]; }
	a.zbuffer += len;
	a.zoutPos += len;
	return Result.ok(null);
}

function parseZlibHeader(this a: ZBuf): Result<void, InflateError> {
	const cmf = a.zget8() as int32;
	const cm = cmf & 15;
	const flg = a.zget8() as int32;
	if (a.zeof()) { return Result.err(InflateError.BadHeader); }
	if ((cmf * 256 + flg) % 31 != 0) { return Result.err(InflateError.BadHeader); }
	if ((flg & 32) != 0) { return Result.err(InflateError.PresetDictionary); }
	if (cm != 8) { return Result.err(InflateError.BadCompression); }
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

function parseZlib(this a: ZBuf, parseHeader: boolean): Result<void, InflateError> {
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
			return Result.err(InflateError.BadBlockType);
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
	const parsed = z.parseZlib(parseHeader);
	if (!parsed.ok) { return Result.err(parsed.error.reason()); }
	return Result.ok({ bytes: z.zout, length: z.zoutPos });
}
