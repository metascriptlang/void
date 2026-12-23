import { INT_MAX, get16be, get32be, get8, skip } from "../stbCommon";
import { zlibDecode } from "../inflate";
import { DEPTH_SCALE, PngDecoder } from "./decoder";
import { createPngImage } from "./pixels";
import { computeTransparency, expandPngPalette } from "./channels";

const CHUNK_CGBI: uint32 = 0x43674249;
const CHUNK_IHDR: uint32 = 0x49484452;
const CHUNK_PLTE: uint32 = 0x504C5445;
const CHUNK_TRNS: uint32 = 0x74524E53;
const CHUNK_IDAT: uint32 = 0x49444154;
const CHUNK_IEND: uint32 = 0x49454E44;

enum Chunk {
	Next,
	Done,
}

function untilNul(text: string): string {
	const end = text.indexOf("\0");
	return end < 0 ? text : text.slice(0, end);
}

function skipCrc(this d: PngDecoder): void {
	d.get32be();
}

export function checkPngHeader(this d: PngDecoder): Result<void, string> {
	const signature: int32[] = [137, 80, 78, 71, 13, 10, 26, 10];
	for (let i: int32 = 0; i < 8; i++) {
		if (d.get8() != signature[i]) { return Result.err("bad png sig"); }
	}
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

export function parsePngFile(this d: PngDecoder, reqComp: int32): Result<void, string> {
	try d.checkPngHeader();
	while (true) {
		const length = d.get32be();
		const chunkType = d.get32be();
		const step = try d.readChunk(chunkType, length, reqComp);
		if (step == Chunk.Done) { return Result.ok(null); }
		d.skipCrc();
	}
}
