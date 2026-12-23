// Void Asset — OpenEXR pictures, for an app that loads one:
//
//     useExr();                           // once, before the first load
//     const sky = loadImage("sky.exr");
//
// Every compression three.js reads (EXRLoader.js @61de141): none, RLE, ZIPS, ZIP, PIZ, PXR24, B44, B44A,
// DWAA and DWAB; half and float samples, in scanlines or tiles, of red, green, blue and alpha, of
// luminance, or of luminance and chroma; the largest level of a file with mips, and the first part of
// a file with several. The layout is OpenEXR's own (OpenEXRCore chunk.c, unpack.c @v3.4.6). Colour is taken
// as linear Rec. 709 whatever the file's chromaticities say, as in three.js, Godot and Bevy.
//
// Copyright (c) Contributors to the OpenEXR Project and (c) 2014-2017 Syoyo Fujita, BSD-3-Clause:
// openexr-LICENSE.md.

import { FloatPixels, MAX_IMAGE_SIDE, floatSizeProblem, isExr } from "./imageTypes";
import { decodeExrWith } from "./exrDecoder";
import { int32At, lengthAt, longLengthAt, spells, uint32At } from "./littleEndian";
import {
	EXR_SAMPLES, ExrChunk, ExrPlane, ExrSample, planeRow, samplesIn, wordsEach,
} from "./exrChunk";
import { planarOf, readB44, readPxr24, readRle, readZip } from "./exrPacked";
import { readPiz } from "./exrPiz";
import { dwaCurve, readDwa } from "./exrDwa";
import { HALF_ONE, finite, floatOf, halfOf, halfOfBits } from "./hdrHalf";

when (emcc && !voidWorker) { import { decodeBesideFrame } from "./pictureWorkers"; }

export function useExr(): void {
	decodeExrWith(decodeExr);
	when (emcc && !voidWorker) { decodeBesideFrame("pictureWorker.ms -d:voidPictureExr"); }
}

const TILED: int32 = 0x02;
const DEEP: int32 = 0x08;
const MULTI_PART: int32 = 0x10;
const HEADER_AT: int32 = 8;
const LONGEST_NAME: int32 = 255;
const MOST_CHUNK_BYTES: int64 = 1073741824;

enum Compression { None, Rle, Zips, Zip, Piz, Pxr24, B44, B44a, Dwaa, Dwab }

const COMPRESSIONS: readonly Compression[] = [
	Compression.None, Compression.Rle, Compression.Zips, Compression.Zip, Compression.Piz, Compression.Pxr24,
	Compression.B44, Compression.B44a, Compression.Dwaa, Compression.Dwab,
];

function linesEach(compression: Compression): int32 {
	return match (compression) {
		Compression.None | Compression.Rle | Compression.Zips => 1,
		Compression.Zip | Compression.Pxr24 => 16,
		Compression.Piz | Compression.B44 | Compression.B44a | Compression.Dwaa => 32,
		Compression.Dwab => 256,
	};
}

struct Channel {
	name: string;
	sample: ExrSample;
	linear: boolean;
	acrossEvery: int32;
	downEvery: int32;
	// Which of a texel's four halves it is, or -1 for one that is not drawn.
	slot: int32;
}

struct ExrHeader {
	width: int32;
	height: int32;
	top: int32;
	channels: Vec<Channel>;
	compression: Compression;
	// 0 by 0 for a file in scanlines.
	tileWidth: int32;
	tileHeight: int32;
	severalParts: boolean;
	// Red, green and blue are luminance and two chroma differences until the end.
	chroma: boolean;
	grey: boolean;
	chunks: int32;
	table: int32;
}

struct Name {
	text: string;
	end: int32;
}

// A name up to its 0 byte, or null when it does not end by `limit`.
function nameAt(bytes: Readonly<Span<uint8>>, at: int32, limit: int32): Name | null {
	let text = "";
	for (let i: int32 = at; i < limit && i - at <= LONGEST_NAME; i++) {
		if (bytes[i] == 0) { return { text: text, end: i + 1 }; }
		text += String.fromCharCode(bytes[i] as int32);
	}
	return null;
}

const CUT_HEADER = "its header is broken or cut short";

function channelsIn(bytes: Readonly<Span<uint8>>, from: int32, end: int32): Vec<Channel> | null {
	let channels: Vec<Channel> = [];
	let at: int32 = from;
	while (at < end && bytes[at] != 0) {
		const name = nameAt(bytes, at, end);
		if (name === null || end - name.end < 16) { return null; }
		const sample = lengthAt(bytes, name.end);
		const across = lengthAt(bytes, name.end + 8);
		const down = lengthAt(bytes, name.end + 12);
		if (sample < 0 || sample >= EXR_SAMPLES.length) { return null; }
		if (across < 1 || across > MAX_IMAGE_SIDE || down < 1 || down > MAX_IMAGE_SIDE) { return null; }
		channels.push({
			name: name.text, sample: EXR_SAMPLES[sample], linear: bytes[name.end + 4] != 0,
			acrossEvery: across, downEvery: down, slot: -1,
		});
		at = name.end + 16;
	}
	return at < end && channels.length > 0 ? channels : null;
}

function compressionName(code: int32): string {
	return match (code) {
		10 | 11 => "HTJ2K",
		12 => "LJ2K",
		13 => "Zstandard",
		_ => `number ${code}`,
	};
}

// Gives each channel its place in a texel: luminance and chroma, else red, green and blue, else
// luminance alone, each with or without alpha (three.js EXRLoader.js:2966-3009).
function placed(ref header: ExrHeader): string {
	const names: string[] = [];
	for (const channel of header.channels) { names.push(channel.name); }
	header.chroma = names.includes("Y") && names.includes("RY") && names.includes("BY");
	header.grey = !header.chroma && !(names.includes("R") && names.includes("G") && names.includes("B"));
	if (header.grey && !names.includes("Y")) {
		return `it has neither R, G and B nor Y among its channels (${names.join(", ")})`;
	}
	const slots: string[] = header.chroma ? ["Y", "RY", "BY", "A"] : header.grey ? ["Y", "", "", "A"] : ["R", "G", "B", "A"];
	for (let c: int32 = 0; c < header.channels.length; c++) {
		const slot = slots.indexOf(names[c]) as int32;
		if (slot >= 0 && header.channels[c].sample == ExrSample.Uint) { return `its channel ${names[c]} holds whole numbers, not colour`; }
		header.channels[c].slot = slot;
	}
	return "";
}

// What the attributes of a part say, before any of it is held to be right.
struct Attributes {
	channels: Vec<Channel>;
	compression: int32;
	left: int32;
	top: int32;
	width: int64;
	height: int64;
	tiled: boolean;
	tileWidth: int32;
	tileHeight: int32;
	deep: boolean;
	end: int32;
}

// One attribute of `size` bytes at `at`; one Void has no use for is passed over.
function readAttribute(
	ref found: Attributes, attribute: string, bytes: Readonly<Span<uint8>>, at: int32, size: int32,
): Result<void, string> {
	match (attribute) {
		"channels chlist" => {
			const channels = channelsIn(bytes, at, at + size);
			if (channels === null) { return Result.err("its list of channels is broken"); }
			found.channels = channels;
		},
		"compression compression" when size >= 1 => { found.compression = bytes[at] as int32; },
		"dataWindow box2i" when size >= 16 => {
			found.left = int32At(bytes, at);
			found.top = int32At(bytes, at + 4);
			found.width = (int32At(bytes, at + 8) as int64) - (found.left as int64) + 1;
			found.height = (int32At(bytes, at + 12) as int64) - (found.top as int64) + 1;
		},
		"tiles tiledesc" when size >= 9 => {
			found.tileWidth = lengthAt(bytes, at);
			found.tileHeight = lengthAt(bytes, at + 4);
		},
		"type string" => {
			found.tiled = spells(bytes, at, "tiledimage") || spells(bytes, at, "deeptile");
			found.deep = spells(bytes, at, "deep");
		},
		_ => {},
	};
	return Result.ok(null);
}

function attributesOf(bytes: Readonly<Span<uint8>>, flags: int32): Result<Attributes, string> {
	let found: Attributes = {
		channels: [], compression: -1, left: 0, top: 0, width: 0, height: 0,
		tiled: (flags & TILED) != 0, tileWidth: 0, tileHeight: 0, deep: (flags & DEEP) != 0,
		end: HEADER_AT,
	};
	while (true) {
		const name = nameAt(bytes, found.end, bytes.length);
		if (name === null) { return Result.err(CUT_HEADER); }
		found.end = name.end;
		if (name.text == "") { return Result.ok(found); }
		const kind = nameAt(bytes, name.end, bytes.length);
		if (kind === null || bytes.length - kind.end < 4) { return Result.err(CUT_HEADER); }
		const size = lengthAt(bytes, kind.end);
		const at: int32 = kind.end + 4;
		if (size < 0 || size > bytes.length - at) { return Result.err(CUT_HEADER); }
		try readAttribute(found, `${name.text} ${kind.text}`, bytes, at, size);
		found.end = at + size;
	}
}

// Why Void does not draw a picture of these attributes, or "".
function refusalOf(found: Readonly<Attributes>): string {
	if (found.deep) {
		return "it is a deep picture, with several samples a pixel; flatten it first";
	}
	if (found.channels.length == 0 || found.compression < 0) { return CUT_HEADER; }
	const problem = floatSizeProblem(found.width, found.height);
	if (problem != "") { return problem; }
	if (found.compression >= COMPRESSIONS.length) {
		const name = compressionName(found.compression);
		return `its compression, ${name}, is not read; save it with ZIP, PIZ or DWAA`;
	}
	if (found.tiled && (found.tileWidth < 1 || found.tileHeight < 1)) {
		return "its tiles have no size";
	}
	for (const channel of found.channels) {
		const thinned = channel.acrossEvery != 1 || channel.downEvery != 1;
		const outOfStep = found.left % channel.acrossEvery != 0
			|| found.top % channel.downEvery != 0;
		if (thinned && (found.tiled || outOfStep)) {
			return `its channel ${channel.name} is thinned out of step with the picture`;
		}
	}
	return "";
}

// The attributes of the first part, and where the chunks of its largest level are listed.
function headerOf(bytes: Readonly<Span<uint8>>): Result<ExrHeader, string> {
	if (!isExr(bytes) || bytes.length < HEADER_AT) { return Result.err("not an OpenEXR picture"); }
	if (bytes[4] != 2) { return Result.err(`version ${bytes[4]} of OpenEXR is not read, only 2`); }
	const flags = bytes[5] as int32;
	const found = try attributesOf(bytes, flags);
	const refusal = refusalOf(found);
	if (refusal != "") { return Result.err(refusal); }
	const width = found.width as int32;
	const height = found.height as int32;
	const severalParts = (flags & MULTI_PART) != 0;
	const table = severalParts ? afterOtherParts(bytes, found.end) : found.end;
	let header: ExrHeader = {
		width: width, height: height, top: found.top, channels: found.channels,
		compression: COMPRESSIONS[found.compression],
		tileWidth: found.tiled ? Math.min(found.tileWidth, width) : 0,
		tileHeight: found.tiled ? Math.min(found.tileHeight, height) : 0,
		severalParts: severalParts, chroma: false, grey: false, chunks: 0, table: table,
	};
	const misplaced = placed(header);
	if (misplaced != "") { return Result.err(misplaced); }
	header.chunks = found.tiled
		? piecesOf(width, header.tileWidth) * piecesOf(height, header.tileHeight)
		: piecesOf(height, linesEach(header.compression));
	if (table < 0 || (header.chunks as int64) * 8 > ((bytes.length - table) as int64)) {
		return Result.err("its list of blocks is cut short");
	}
	return Result.ok(header);
}

function piecesOf(length: int32, piece: int32): int32 { return (length + piece - 1) / piece; }

// Past the headers of the parts after the first, or -1: the tables follow the last one, the first
// part's first.
function afterOtherParts(bytes: Readonly<Span<uint8>>, from: int32): int32 {
	let at: int32 = from;
	while (true) {
		const name = nameAt(bytes, at, bytes.length);
		if (name === null) { return -1; }
		at = name.end;
		if (name.text == "") { return at; }
		while (true) {
			const kind = nameAt(bytes, at, bytes.length);
			if (kind === null || bytes.length - kind.end < 4) { return -1; }
			const size = lengthAt(bytes, kind.end);
			if (size < 0 || size > bytes.length - kind.end - 4) { return -1; }
			const next = nameAt(bytes, kind.end + 4 + size, bytes.length);
			if (next === null) { return -1; }
			at = next.end;
			if (next.text == "") { break; }
		}
	}
}

struct Area {
	left: int32;
	top: int32;
	width: int32;
	height: int32;
}

// What each channel holds of `area`, and how many words that is; null for more than a chunk may take.
function chunkOf(header: Readonly<ExrHeader>, area: Area): ExrChunk | null {
	let planes: Vec<ExrPlane> = [];
	let words: int64 = 0;
	for (let c: int32 = 0; c < header.channels.length; c++) {
		const channel: Borrow<Channel> = header.channels[c];
		const width = samplesIn(channel.acrossEvery, area.left, area.width);
		const height = samplesIn(channel.downEvery, area.top, area.height);
		planes.push({
			name: channel.name, sample: channel.sample, linear: channel.linear, acrossEvery: channel.acrossEvery,
			downEvery: channel.downEvery, width: width, height: height, start: words as int32,
		});
		words += (width as int64) * (height as int64) * (wordsEach(channel.sample) as int64);
		if (words * 2 > MOST_CHUNK_BYTES) { return null; }
	}
	return { planes: move planes, top: area.top, lines: area.height, words: words as int32 };
}

function unpacked(
	source: Readonly<Span<uint8>>, chunk: Readonly<ExrChunk>, compression: Compression, curve: Readonly<Span<uint16>>,
): Result<uint16[], string> {
	if (source.length == chunk.words * 2) { return planarOf(source, chunk); }
	return match (compression) {
		Compression.None => planarOf(source, chunk),
		Compression.Rle => readRle(source, chunk),
		Compression.Zips | Compression.Zip => readZip(source, chunk),
		Compression.Piz => readPiz(source, chunk),
		Compression.Pxr24 => readPxr24(source, chunk),
		Compression.B44 | Compression.B44a => readB44(source, chunk),
		Compression.Dwaa | Compression.Dwab => readDwa(source, chunk, curve),
	};
}

@inline
function halfAt(words: Readonly<Span<uint16>>, at: int32, sample: ExrSample): uint16 {
	if (sample == ExrSample.Half) { return finite(words[at]); }
	return halfOfBits((words[at] as uint32) | ((words[at + 1] as uint32) << 16));
}

// The samples of a chunk into the picture; one that stands for several texels goes into each.
function place(header: Readonly<ExrHeader>, area: Area, chunk: Readonly<ExrChunk>, words: Readonly<Span<uint16>>, halves: Span<uint16>): void {
	for (let c: int32 = 0; c < chunk.planes.length; c++) {
		const plane: Borrow<ExrPlane> = chunk.planes[c];
		const slot = header.channels[c].slot;
		if (slot < 0) { continue; }
		const each: int32 = wordsEach(plane.sample);
		for (let y: int32 = area.top; y < area.top + area.height; y++) {
			const row: int32 = planeRow(plane.downEvery, area.top, y);
			if (row < 0) { continue; }
			const from: int32 = plane.start + row * plane.width * each;
			const below: int32 = Math.min(header.height, y + plane.downEvery);
			for (let down: int32 = y; down < below; down++) {
				const to: int32 = (down * header.width + area.left) * 4 + slot;
				for (let x: int32 = 0; x < area.width; x++) {
					halves[to + x * 4] = halfAt(words, from + x / plane.acrossEvery * each, plane.sample);
				}
			}
		}
	}
}

// ImfRgbaYca.cpp's YCAtoRGB for Rec. 709 (three.js EXRLoader.js:3309-3356).
function unchroma(halves: Span<uint16>): void {
	for (let i: int32 = 0; i + 3 < halves.length; i += 4) {
		const luminance = floatOf(halves[i]) as float64;
		const red = (floatOf(halves[i + 1]) as float64 + 1.0) * luminance;
		const blue = (floatOf(halves[i + 2]) as float64 + 1.0) * luminance;
		const green = (luminance - red * 0.2126 - blue * 0.0722) / 0.7152;
		halves[i] = halfOf(Math.max(0.0, red) as float32);
		halves[i + 1] = halfOf(Math.max(0.0, green) as float32);
		halves[i + 2] = halfOf(Math.max(0.0, blue) as float32);
	}
}

// The part of the picture block `i` of the table holds.
function areaOf(header: Readonly<ExrHeader>, i: int32): Area {
	if (header.tileWidth == 0) {
		const lines: int32 = linesEach(header.compression);
		return { left: 0, top: i * lines, width: header.width, height: Math.min(lines, header.height - i * lines) };
	}
	const across: int32 = piecesOf(header.width, header.tileWidth);
	const left: int32 = i % across * header.tileWidth;
	const top: int32 = i / across * header.tileHeight;
	return {
		left: left, top: top,
		width: Math.min(header.tileWidth, header.width - left), height: Math.min(header.tileHeight, header.height - top),
	};
}

// Whether the block at `at` says it is the one the table has there, so none stands in for another.
function isBlock(header: Readonly<ExrHeader>, area: Area, bytes: Readonly<Span<uint8>>, at: int32): boolean {
	const place: int32 = header.severalParts ? at + 4 : at;
	if (header.severalParts && uint32At(bytes, at) != 0) { return false; }
	if (header.tileWidth == 0) { return int32At(bytes, place) == header.top + area.top; }
	return lengthAt(bytes, place) == area.left / header.tileWidth && lengthAt(bytes, place + 4) == area.top / header.tileHeight &&
		uint32At(bytes, place + 8) == 0 && uint32At(bytes, place + 12) == 0;
}

export function decodeExr(bytes: Readonly<Span<uint8>>): Result<FloatPixels, string> {
	const header = try headerOf(bytes);
	const tiled = header.tileWidth > 0;
	const headBytes: int32 = (header.severalParts ? 4 : 0) + (tiled ? 20 : 8);
	const lossy = header.compression == Compression.Dwaa || header.compression == Compression.Dwab;
	const curve: uint16[] = lossy ? dwaCurve() : [];
	for (let i: int32 = 0; i < header.chunks; i++) {
		const at = longLengthAt(bytes, header.table + i * 8);
		if (at < header.table + header.chunks * 8 || at > bytes.length - headBytes) { return Result.err("one of its blocks is missing"); }
	}
	const halves: uint16[] = new Array<uint16>(header.width * header.height * 4);
	for (let i: int32 = 0; i < halves.length; i += 4) {
		halves[i] = 0;
		halves[i + 1] = 0;
		halves[i + 2] = 0;
		halves[i + 3] = HALF_ONE;
	}
	for (let i: int32 = 0; i < header.chunks; i++) {
		const at: int32 = longLengthAt(bytes, header.table + i * 8);
		const area = areaOf(header, i);
		const from: int32 = at + headBytes;
		const size = lengthAt(bytes, from - 4);
		if (!isBlock(header, area, bytes, at) || size < 0 || size > bytes.length - from) {
			return Result.err(`its block ${i} is broken or cut short`);
		}
		const chunk = chunkOf(header, area);
		if (chunk === null) { return Result.err("one of its blocks is larger than 1 GB"); }
		if (chunk.words == 0) { continue; }
		const words = unpacked(bytes[from..from + size], chunk, header.compression, curve);
		if (!words.ok) { return Result.err(words.error); }
		place(header, area, chunk, words.value, halves);
	}
	if (header.chroma) { unchroma(halves); }
	if (header.grey) {
		for (let i: int32 = 0; i < halves.length; i += 4) {
			halves[i + 1] = halves[i];
			halves[i + 2] = halves[i];
		}
	}
	return Result.ok({ halves: halves, width: header.width, height: header.height });
}
