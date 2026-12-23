// Void Asset — the GIF decoder: stb_image.h's GIF path (LZW, interlace, local and global palettes,
// transparency, frame composition and disposal, delays) as stbi_load_gif_from_memory runs it,
// and Void's own scanner that counts the frames and finds what stb_image cannot decode. Alike
// on every target. Pixels are one 0xAABBGGRR word each.

import { StbContext, get16le, get8, mad3Valid, skip, zeros32, zeros8 } from "./stbCommon";
import { isGif } from "./imageTypes";

export struct GifFrames {
	width: int32;
	height: int32;
	frameCount: int32;
	pixels: uint32[];
	delays: Vec<int32>;
}

export struct GifScan {
	width: int32;
	height: int32;
	frameCount: int32;
}

export enum GifScanError {
	Undecodable,
	Disposal3,
}

const GIF_SCAN_MAX_FRAMES: int32 = 0xFFFFFFF;
const LZW_CODES: int32 = 8192;

function skipSubBlocks(b: Readonly<Span<uint8>>, n: int64, start: int64): int64 {
	let i = start;
	while (true) {
		if (i >= n) { return -1; }
		const size = b[i as int32] as int64;
		i++;
		if (size == 0) { return i; }
		i += size;
		if (i > n) { return -1; }
	}
}

// What a GIF holds before stb_image decodes it: its canvas, its frame count, and a disposal
// method 3 on a frame past the first, which stb_image answers by reading before its buffer.
export function gifScan(bytes: Readonly<Span<uint8>>): Result<GifScan, GifScanError> {
	const b = bytes;
	const n = b.length as int64;
	if (n < 13 || !isGif(b)) { return Result.err(GifScanError.Undecodable); }
	const width = (b[6] as int32) | ((b[7] as int32) << 8);
	const height = (b[8] as int32) | ((b[9] as int32) << 8);
	let i: int64 = 13;
	if (((b[10] as int32) & 0x80) != 0) { i += (3 as int64) << (((b[10] as int64) & 7) + 1); }
	let frames: int64 = 0;
	let restoringFrame: int64 = -1;
	let disposal: int32 = 0;
	while (i < n) {
		const tag = b[i as int32] as int32;
		i++;
		if (tag == 0x3B) {
			if (frames == 0 || width == 0 || height == 0) { return Result.err(GifScanError.Undecodable); }
			if (restoringFrame >= 0) { return Result.err(GifScanError.Disposal3); }
			if (frames > (GIF_SCAN_MAX_FRAMES as int64)) { return Result.err(GifScanError.Undecodable); }
			return Result.ok({ width: width, height: height, frameCount: frames as int32 });
		}
		if (tag == 0x21) {
			if (i + 1 >= n) { return Result.err(GifScanError.Undecodable); }
			const label = b[i as int32] as int32;
			i++;
			if (label == 0xF9) {
				if (i + 2 >= n) { return Result.err(GifScanError.Undecodable); }
				disposal = ((b[(i + 1) as int32] as int32) >> 2) & 7;
			}
			i = skipSubBlocks(b, n, i);
		} else if (tag == 0x2C) {
			if (i + 9 >= n) { return Result.err(GifScanError.Undecodable); }
			const packed = b[(i + 8) as int32] as int32;
			i += 9;
			if ((packed & 0x80) != 0) { i += (3 as int64) << (((packed & 7) as int64) + 1); }
			i++;
			if (i >= n) { return Result.err(GifScanError.Undecodable); }
			i = skipSubBlocks(b, n, i);
			if (disposal == 3 && frames >= 1 && restoringFrame < 0) { restoringFrame = frames; }
			frames++;
		} else {
			return Result.err(GifScanError.Undecodable);
		}
		if (i < 0) { return Result.err(GifScanError.Undecodable); }
	}
	return Result.err(GifScanError.Undecodable);
}

class GifDecoder extends StbContext {
	maxSide: int32;
	w: int32 = 0;
	h: int32 = 0;
	started: boolean = false;
	out: uint8[] = [];
	background: uint8[] = [];
	history: uint8[] = [];
	flags: int32 = 0;
	bgindex: int32 = 0;
	ratio: int32 = 0;
	transparent: int32 = 0;
	eflags: int32 = 0;
	pal: uint8[] = zeros8(1024);
	lpal: uint8[] = zeros8(1024);
	codePrefix: int32[] = zeros32(LZW_CODES);
	codeFirst: uint8[] = zeros8(LZW_CODES);
	codeSuffix: uint8[] = zeros8(LZW_CODES);
	localTable: boolean = false;
	parse: int32 = 0;
	step: int32 = 0;
	lflags: int32 = 0;
	startX: int32 = 0;
	startY: int32 = 0;
	maxX: int32 = 0;
	maxY: int32 = 0;
	curX: int32 = 0;
	curY: int32 = 0;
	lineSize: int32 = 0;
	delay: int32 = 0;

	constructor(bytes: Readonly<Span<uint8>>, maxSide: int32) {
		super(bytes);
		this.maxSide = maxSide;
	}
}

function parseColortable(this g: GifDecoder, pal: uint8[], numEntries: int32, transp: int32): void {
	for (let i: int32 = 0; i < numEntries; i++) {
		pal[i * 4 + 2] = g.get8() as uint8;
		pal[i * 4 + 1] = g.get8() as uint8;
		pal[i * 4] = g.get8() as uint8;
		pal[i * 4 + 3] = transp == i ? 0 : 255;
	}
}

function gifHeader(this g: GifDecoder): Result<void, string> {
	if (g.get8() != 0x47 || g.get8() != 0x49 || g.get8() != 0x46 || g.get8() != 0x38) {
		return Result.err("not GIF");
	}
	const version = g.get8();
	if (version != 0x37 && version != 0x39) { return Result.err("not GIF"); }
	if (g.get8() != 0x61) { return Result.err("not GIF"); }

	g.w = g.get16le();
	g.h = g.get16le();
	g.flags = g.get8();
	g.bgindex = g.get8();
	g.ratio = g.get8();
	g.transparent = -1;

	if (g.w > g.maxSide) { return Result.err("too large"); }
	if (g.h > g.maxSide) { return Result.err("too large"); }

	if ((g.flags & 0x80) != 0) { g.parseColortable(g.pal, 2 << (g.flags & 7), -1); }
	return Result.ok(null);
}

function outGifCode(this g: GifDecoder, code: int32): void {
	if (g.codePrefix[code] >= 0) { g.outGifCode(g.codePrefix[code]); }

	if (g.curY >= g.maxY) { return; }

	const idx = g.curX + g.curY;
	g.history[idx / 4] = 1;

	const table = g.localTable ? g.lpal : g.pal;
	const c = (g.codeSuffix[code] as int32) * 4;
	if ((table[c + 3] as int32) > 128) {
		g.out[idx] = table[c + 2];
		g.out[idx + 1] = table[c + 1];
		g.out[idx + 2] = table[c];
		g.out[idx + 3] = table[c + 3];
	}
	g.curX += 4;

	if (g.curX >= g.maxX) {
		g.curX = g.startX;
		g.curY += g.step;

		while (g.curY >= g.maxY && g.parse > 0) {
			g.step = (1 << g.parse) * g.lineSize;
			g.curY = g.startY + (g.step >> 1);
			g.parse--;
		}
	}
}

function processGifRaster(this g: GifDecoder): Result<void, string> {
	const lzwCs = g.get8();
	if (lzwCs > 12) { return Result.err(""); }
	const clear = 1 << lzwCs;
	let first: boolean = true;
	let codesize = lzwCs + 1;
	let codemask = (1 << codesize) - 1;
	let bits: int32 = 0;
	let validBits: int32 = 0;
	for (let initCode: int32 = 0; initCode < clear; initCode++) {
		g.codePrefix[initCode] = -1;
		g.codeFirst[initCode] = initCode as uint8;
		g.codeSuffix[initCode] = initCode as uint8;
	}

	let avail = clear + 2;
	let oldcode: int32 = -1;

	let len: int32 = 0;
	while (true) {
		if (validBits < codesize) {
			if (len == 0) {
				len = g.get8();
				if (len == 0) { return Result.ok(null); }
			}
			len--;
			bits = bits | (g.get8() << validBits);
			validBits += 8;
		} else {
			const code = bits & codemask;
			bits = bits >> codesize;
			validBits -= codesize;
			if (code == clear) {
				codesize = lzwCs + 1;
				codemask = (1 << codesize) - 1;
				avail = clear + 2;
				oldcode = -1;
				first = false;
			} else if (code == clear + 1) {
				g.skip(len);
				len = g.get8();
				while (len > 0) {
					g.skip(len);
					len = g.get8();
				}
				return Result.ok(null);
			} else if (code <= avail) {
				if (first) { return Result.err("no clear code"); }

				if (oldcode >= 0) {
					const p = avail;
					avail++;
					if (avail > 8192) { return Result.err("too many codes"); }

					g.codePrefix[p] = oldcode;
					g.codeFirst[p] = g.codeFirst[oldcode];
					g.codeSuffix[p] = code == avail ? g.codeFirst[p] : g.codeFirst[code];
				} else if (code == avail) {
					return Result.err("illegal code in raster");
				}

				g.outGifCode(code);

				if ((avail & codemask) == 0 && avail <= 0x0FFF) {
					codesize++;
					codemask = (1 << codesize) - 1;
				}

				oldcode = code;
			} else {
				return Result.err("illegal code in raster");
			}
		}
	}
}

enum Frame {
	Next,
	End,
}

function openCanvas(this g: GifDecoder): Result<void, string> {
	try g.gifHeader();
	if (!mad3Valid(4, g.w, g.h, 0)) { return Result.err("GIF image is too large"); }
	const pcount = g.w * g.h;
	g.out = zeros8(4 * pcount);
	g.background = zeros8(4 * pcount);
	g.history = zeros8(pcount);
	g.started = true;
	return Result.ok(null);
}

// Disposal method 3 on a frame past the first would read before stb_image's buffer, so it is
// refused here, which gifScan refuses first.
function disposeFrame(this g: GifDecoder, hasTwoBack: boolean): Result<void, string> {
	let dispose = (g.eflags & 0x1C) >> 2;
	if (dispose == 3 && !hasTwoBack) { dispose = 2; }
	if (dispose == 3) { return Result.err("GIF disposal method 3"); }
	if (dispose == 2) {
		for (let pi: int32 = 0; pi < g.w * g.h; pi++) {
			if (g.history[pi] != 0) { putTexel(g.out, pi, g.background, pi); }
		}
	}
	for (let i: int32 = 0; i < g.out.length; i++) { g.background[i] = g.out[i]; }
	return Result.ok(null);
}

@inline
function putTexel(out: Span<uint8>, to: int32, from: Readonly<Span<uint8>>, at: int32): void {
	for (let n: int32 = 0; n < 4; n++) { out[to * 4 + n] = from[at * 4 + n]; }
}

// An image descriptor and its raster, onto the canvas.
function readImage(this g: GifDecoder, firstFrame: boolean): Result<void, string> {
	const x = g.get16le();
	const y = g.get16le();
	const w = g.get16le();
	const h = g.get16le();
	if (((x + w) > g.w) || ((y + h) > g.h)) { return Result.err("bad Image Descriptor"); }

	g.lineSize = g.w * 4;
	g.startX = x * 4;
	g.startY = y * g.lineSize;
	g.maxX = g.startX + w * 4;
	g.maxY = g.startY + h * g.lineSize;
	g.curX = g.startX;
	g.curY = w == 0 ? g.maxY : g.startY;

	g.lflags = g.get8();
	const interlaced = (g.lflags & 0x40) != 0;
	g.step = interlaced ? 8 * g.lineSize : g.lineSize;
	g.parse = interlaced ? 3 : 0;

	g.localTable = (g.lflags & 0x80) != 0;
	if (g.localTable) {
		const transparent = (g.eflags & 0x01) != 0 ? g.transparent : -1;
		g.parseColortable(g.lpal, 2 << (g.lflags & 7), transparent);
	} else if ((g.flags & 0x80) == 0) {
		return Result.err("missing color table");
	}

	try g.processGifRaster();

	if (firstFrame && g.bgindex > 0) {
		for (let pi: int32 = 0; pi < g.w * g.h; pi++) {
			if (g.history[pi] == 0) {
				g.pal[g.bgindex * 4 + 3] = 255;
				putTexel(g.out, pi, g.pal, g.bgindex);
			}
		}
	}
	return Result.ok(null);
}

// A graphic control extension says how the next frame is shown; any other is passed over.
function readExtension(this g: GifDecoder): void {
	if (g.get8() == 0xF9) {
		const len = g.get8();
		if (len != 4) {
			g.skip(len);
			return;
		}
		g.eflags = g.get8();
		g.delay = 10 * g.get16le();
		if (g.transparent >= 0) { g.pal[g.transparent * 4 + 3] = 255; }
		if ((g.eflags & 0x01) != 0) {
			g.transparent = g.get8();
			g.pal[g.transparent * 4 + 3] = 0;
		} else {
			g.skip(1);
			g.transparent = -1;
		}
	}
	let len = g.get8();
	while (len != 0) {
		g.skip(len);
		len = g.get8();
	}
}

// The next frame composed on g.out: Next when there is one, End on the stream terminator.
function gifLoadNext(this g: GifDecoder, hasTwoBack: boolean): Result<Frame, string> {
	const firstFrame = !g.started;
	if (firstFrame) {
		try g.openCanvas();
	} else {
		try g.disposeFrame(hasTwoBack);
	}
	for (let i: int32 = 0; i < g.history.length; i++) { g.history[i] = 0; }

	while (true) {
		const tag = g.get8();
		if (tag == 0x2C) {
			try g.readImage(firstFrame);
			return Result.ok(Frame.Next);
		}
		if (tag == 0x3B) { return Result.ok(Frame.End); }
		if (tag != 0x21) { return Result.err("unknown code"); }
		g.readExtension();
	}
}

// stbi_load_gif_from_memory with 4 channels: every frame as the whole canvas, in one Vec, and
// each frame's delay in milliseconds as the file gives it. A frame that fails to decode ends
// the stream, as it does there, so the frame count is what decoded.
export function decodeGif(bytes: Readonly<Span<uint8>>, maxSide: int32): Result<GifFrames, string> {
	const g = new GifDecoder(bytes, maxSide);
	if (!isGif(bytes)) { return Result.err("not GIF"); }
	let pixels: uint32[] = [];
	let delays: Vec<int32> = [];
	let layers: int32 = 0;
	while (true) {
		const frame = g.gifLoadNext(layers >= 2);
		if (!frame.ok && layers == 0) { return Result.err(frame.error); }
		if (!frame.ok || frame.value == Frame.End) { break; }
		layers++;
		const pcount = g.w * g.h;
		for (let pi: int32 = 0; pi < pcount; pi++) {
			const at = pi * 4;
			pixels.push(
				(g.out[at] as uint32) | ((g.out[at + 1] as uint32) << 8) | ((g.out[at + 2] as uint32) << 16)
					| ((g.out[at + 3] as uint32) << 24),
			);
		}
		delays.push(g.delay);
	}
	if (layers == 0) { return Result.err(""); }
	return Result.ok({
		width: g.w, height: g.h, frameCount: layers, pixels: move pixels, delays: move delays,
	});
}
