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

import { FloatPixels } from "./imageTypes";
import { int32At, lengthAt, longLengthAt, uint32At } from "./littleEndian";
import { decodeExrWith } from "./exrDecoder";
import { ExrChunk, ExrPlane, ExrSample, planeRow, samplesIn, wordsEach } from "./exrChunk";
import { Channel, Compression, ExrHeader, headerOf, linesEach, piecesOf } from "./exrHeader";
import { planarOf, readB44, readPxr24, readRle, readZip } from "./exrPacked";
import { readPiz } from "./exrPiz";
import { dwaCurve } from "./exrCosines";
import { readDwa } from "./exrDwa";
import { HALF_ONE, finite, floatOf, halfOf, halfOfBits } from "./hdrHalf";

when (emcc && !voidWorker) { import { decodeBesideFrame } from "./pictureWorkers"; }

export function useExr(): void {
	decodeExrWith(decodeExr);
	when (emcc && !voidWorker) { decodeBesideFrame("pictureWorker.ms -d:voidPictureExr"); }
}

const MOST_CHUNK_BYTES: int64 = 1073741824;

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
