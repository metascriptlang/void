// Void Asset — Radiance .hdr pictures. The header is read as Babylon does (Misc/HighDynamicRange/hdr.ts
// @dafb8b0), and each scanline by its own form, with the old runs of 1 1 1 n, as Radiance does
// (src/common/color.c oldreadcolrs, freadcolrs @3b06e450). A mantissa counts 1/256, as in both;
// three.js and Godot divide by 255. EXPOSURE and GAMMA are left to the app, as in all four.

import { FloatPixels, floatSizeProblem, isHdr } from "./imageTypes";
import { HALF_ONE, halfOf } from "./hdrHalf";

const NEWLINE: int32 = 10;
const FORMAT = "FORMAT=";
const LONGEST_HEADER_LINE: int32 = 1024;
const SHORTEST_RUN_LINE: int32 = 8;
const LONGEST_RUN_LINE: int32 = 32767;
const BROKEN: int32 = -1;

struct HdrHeader {
	width: int32;
	height: int32;
	pixels: int32;
}

// The line at `from` without the white space around it.
function lineAt(bytes: Readonly<Span<uint8>>, from: int32): string {
	let line = "";
	const end: int32 = Math.min(bytes.length, from + LONGEST_HEADER_LINE);
	for (let at: int32 = from; at < end && bytes[at] != NEWLINE; at++) {
		line += String.fromCharCode(bytes[at] as int32);
	}
	return line.trim();
}

// Where the line after the one at `from` starts, or BROKEN when that one never ends.
function lineAfter(bytes: Readonly<Span<uint8>>, from: int32): int32 {
	let at: int32 = from;
	while (at < bytes.length && bytes[at] != NEWLINE) { at++; }
	return at < bytes.length ? at + 1 : BROKEN;
}

function countOf(text: string): int64 {
	let count: int64 = 0;
	for (let i: int32 = 0; i < text.length; i++) {
		const digit: int32 = text.charCodeAt(i) - 48;
		if (digit < 0 || digit > 9) { return 0; }
		if (count > 1000000000) { return count; }
		count = count * 10 + (digit as int64);
	}
	return count;
}

function headerOf(bytes: Readonly<Span<uint8>>): Result<HdrHeader, string> {
	if (!isHdr(bytes)) { return Result.err("not a Radiance picture"); }
	let at: int32 = lineAfter(bytes, 0);
	let format = "";
	while (at != BROKEN) {
		const line = lineAt(bytes, at);
		at = lineAfter(bytes, at);
		if (line == "") { break; }
		if (line.startsWith(FORMAT)) { format = line.substring(FORMAT.length); }
	}
	if (at == BROKEN) { return Result.err("its header is cut short"); }
	if (format != "32-bit_rle_rgbe") { return Result.err(`its pixels are "${format}", and only 32-bit_rle_rgbe is read`); }
	const axes = lineAt(bytes, at).split(" ");
	at = lineAfter(bytes, at);
	if (at == BROKEN || axes.length != 4) { return Result.err("its header names no size"); }
	if (axes[0] != "-Y" || axes[2] != "+X") {
		return Result.err(`its scanlines run ${axes[0]} ${axes[2]}, and only -Y +X, rows from the top, is read`);
	}
	const width = countOf(axes[3]);
	const height = countOf(axes[1]);
	const problem = floatSizeProblem(width, height);
	if (problem != "") { return Result.err(problem); }
	return Result.ok({ width: width as int32, height: height as int32, pixels: at });
}

// A scanline into `line`: every red, then every green, blue and exponent. Answers where the next one
// starts, or BROKEN.
function readRuns(bytes: Readonly<Span<uint8>>, from: int32, line: Span<uint8>): int32 {
	const width: int32 = line.length / 4;
	let at: int32 = from + 4;
	for (let plane: int32 = 0; plane < 4; plane++) {
		let x: int32 = plane * width;
		const end: int32 = x + width;
		while (x < end) {
			if (bytes.length - at < 2) { return BROKEN; }
			const code = bytes[at] as int32;
			at++;
			const count: int32 = code > 128 ? code - 128 : code;
			if (count == 0 || count > end - x) { return BROKEN; }
			if (code > 128) {
				const value = bytes[at];
				for (let i: int32 = 0; i < count; i++) { line[x + i] = value; }
				at++;
			} else {
				if (count > bytes.length - at) { return BROKEN; }
				for (let i: int32 = 0; i < count; i++) { line[x + i] = bytes[at + i]; }
				at += count;
			}
			x += count;
		}
	}
	return at;
}

function readTexels(bytes: Readonly<Span<uint8>>, from: int32, line: Span<uint8>): int32 {
	const width: int32 = line.length / 4;
	let at: int32 = from;
	let x: int32 = 0;
	let shift: int32 = 0;
	while (x < width) {
		if (bytes.length - at < 4) { return BROKEN; }
		if (bytes[at] == 1 && bytes[at + 1] == 1 && bytes[at + 2] == 1) {
			if (x == 0 || shift > 8) { return BROKEN; }
			const run: int32 = (bytes[at + 3] as int32) << shift;
			if (run > width - x) { return BROKEN; }
			for (let plane: int32 = 0; plane < 4; plane++) {
				const last = line[plane * width + x - 1];
				for (let i: int32 = 0; i < run; i++) { line[plane * width + x + i] = last; }
			}
			x += run;
			shift += 8;
		} else {
			for (let plane: int32 = 0; plane < 4; plane++) { line[plane * width + x] = bytes[at + plane]; }
			x++;
			shift = 0;
		}
		at += 4;
	}
	return at;
}

function inRuns(bytes: Readonly<Span<uint8>>, at: int32, width: int32): boolean {
	return width >= SHORTEST_RUN_LINE && width <= LONGEST_RUN_LINE && bytes[at] == 2 && bytes[at + 1] == 2 && bytes[at + 2] < 128;
}

// The light of a mantissa in the low byte with its exponent in the high one.
function lightOf(): uint16[] {
	const light: uint16[] = new Array<uint16>(65536);
	for (let exponent: int32 = 0; exponent < 256; exponent++) {
		const step: float64 = exponent == 0 ? 0.0 : Math.pow(2.0, (exponent - 136) as float64);
		for (let mantissa: int32 = 0; mantissa < 256; mantissa++) {
			light[exponent * 256 + mantissa] = halfOf(((mantissa as float64) * step) as float32);
		}
	}
	return light;
}

export function decodeHdr(bytes: Readonly<Span<uint8>>): Result<FloatPixels, string> {
	const header = try headerOf(bytes);
	const width = header.width;
	const height = header.height;
	if ((height as int64) * 4 > ((bytes.length - header.pixels) as int64)) { return Result.err("its pixels are cut short"); }
	const light = lightOf();
	let line: Vec<uint8> = new Array(width * 4);
	const halves: uint16[] = new Array<uint16>(width * height * 4);
	let at: int32 = header.pixels;
	let out: int32 = 0;
	for (let y: int32 = 0; y < height; y++) {
		if (bytes.length - at < 4) { return Result.err("its pixels are cut short"); }
		if (inRuns(bytes, at, width)) {
			if ((((bytes[at + 2] as int32) << 8) | (bytes[at + 3] as int32)) != width) {
				return Result.err(`scanline ${y} is of another width`);
			}
			at = readRuns(bytes, at, line);
		} else {
			at = readTexels(bytes, at, line);
		}
		if (at == BROKEN) { return Result.err(`scanline ${y} is broken or cut short`); }
		for (let x: int32 = 0; x < width; x++) {
			const exponent: int32 = (line[3 * width + x] as int32) * 256;
			for (let plane: int32 = 0; plane < 3; plane++) {
				halves[out + plane] = light[exponent + (line[plane * width + x] as int32)];
			}
			halves[out + 3] = HALF_ONE;
			out += 4;
		}
	}
	return Result.ok({ halves: halves, width: width, height: height });
}
