// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

const OPAQUE_BLACK: uint32 = 0xFF000000;

export enum TransformKind {
	Predictor,
	CrossColor,
	SubtractGreen,
	ColorIndexing,
}

export class Transform {
	kind: TransformKind;
	bits: int32;
	width: int32;
	data: uint32[];

	constructor(kind: TransformKind, bits: int32, width: int32, data: uint32[]) {
		this.kind = kind;
		this.bits = bits;
		this.width = width;
		this.data = data;
	}
}

@inline
export function subSampleSize(size: int32, bits: int32): int32 {
	return (size + (1 << bits) - 1) >> bits;
}

@inline
export function addPixels(a: uint32, b: uint32): uint32 {
	const alphaGreen = (a & 0xFF00FF00) + (b & 0xFF00FF00);
	const redBlue = (a & 0x00FF00FF) + (b & 0x00FF00FF);
	return (alphaGreen & 0xFF00FF00) | (redBlue & 0x00FF00FF);
}

function average2(a: uint32, b: uint32): uint32 {
	return (((a ^ b) & 0xFEFEFEFE) >> 1) + (a & b);
}

function channel(pixel: uint32, shift: uint32): int32 {
	return ((pixel >> shift) & 0xFF) as int32;
}

function select(top: uint32, left: uint32, corner: uint32): uint32 {
	let score: int32 = 0;
	for (let shift: uint32 = 0; shift < 32; shift += 8) {
		const c = channel(corner, shift);
		score += (Math.abs(channel(left, shift) - c) - Math.abs(channel(top, shift) - c)) as int32;
	}
	return score <= 0 ? top : left;
}

@inline
export function clip8(v: int32): uint32 {
	return (v < 0 ? 0 : v > 255 ? 255 : v) as uint32;
}

function addSubtractFull(left: uint32, top: uint32, corner: uint32): uint32 {
	let out: uint32 = 0;
	for (let shift: uint32 = 0; shift < 32; shift += 8) {
		const v = channel(left, shift) + channel(top, shift) - channel(corner, shift);
		out = out | (clip8(v) << shift);
	}
	return out;
}

function addSubtractHalf(left: uint32, top: uint32, corner: uint32): uint32 {
	const average = average2(left, top);
	let out: uint32 = 0;
	for (let shift: uint32 = 0; shift < 32; shift += 8) {
		const a = channel(average, shift);
		out = out | (clip8(a + (a - channel(corner, shift)) / 2) << shift);
	}
	return out;
}

function predict(mode: int32, left: uint32, corner: uint32, top: uint32, topRight: uint32): uint32 {
	return match (mode) {
		1 => left,
		2 => top,
		3 => topRight,
		4 => corner,
		5 => average2(average2(left, topRight), top),
		6 => average2(left, corner),
		7 => average2(left, top),
		8 => average2(corner, top),
		9 => average2(top, topRight),
		10 => average2(average2(left, corner), average2(top, topRight)),
		11 => select(top, left, corner),
		12 => addSubtractFull(left, top, corner),
		13 => addSubtractHalf(left, top, corner),
		_ => OPAQUE_BLACK,
	};
}

// The last pixel of a row takes the first of its own row as its top right, as libwebp does.
export function undoPredictor(t: Transform, data: uint32[], height: int32): void {
	const width = t.width;
	data[0] = addPixels(data[0], OPAQUE_BLACK);
	for (let x: int32 = 1; x < width; x++) { data[x] = addPixels(data[x], data[x - 1]); }
	const tiles = subSampleSize(width, t.bits);
	for (let y: int32 = 1; y < height; y++) {
		const row = y * width;
		const modes = (y >> t.bits) * tiles;
		data[row] = addPixels(data[row], data[row - width]);
		let left = data[row];
		for (let x: int32 = 1; x < width; x++) {
			const at = row + x;
			const mode = ((t.data[modes + (x >> t.bits)] >> 8) & 0x0F) as int32;
			const above = at - width;
			left = addPixels(data[at], predict(mode, left, data[above - 1], data[above], data[above + 1]));
			data[at] = left;
		}
	}
}

function signed8(v: int32): int32 {
	return ((v & 0xFF) ^ 0x80) - 0x80;
}

export function undoCrossColor(t: Transform, data: uint32[], height: int32): void {
	const width = t.width;
	const tiles = subSampleSize(width, t.bits);
	for (let y: int32 = 0; y < height; y++) {
		for (let x: int32 = 0; x < width; x++) {
			const at = y * width + x;
			const code = t.data[(y >> t.bits) * tiles + (x >> t.bits)];
			const pixel = data[at];
			const green = signed8(channel(pixel, 8));
			const red = (channel(pixel, 16) + ((signed8(channel(code, 0)) * green) >> 5)) & 0xFF;
			const blue = channel(pixel, 0) + ((signed8(channel(code, 8)) * green) >> 5)
				+ ((signed8(channel(code, 16)) * signed8(red)) >> 5);
			data[at] = (pixel & 0xFF00FF00) | ((red as uint32) << 16) | ((blue & 0xFF) as uint32);
		}
	}
}

export function undoSubtractGreen(data: uint32[]): void {
	for (let i: int32 = 0; i < data.length; i++) {
		const pixel = data[i];
		const green = (pixel >> 8) & 0xFF;
		data[i] = (pixel & 0xFF00FF00) | (((pixel & 0x00FF00FF) + ((green << 16) | green)) & 0x00FF00FF);
	}
}

export function undoColorIndexing(t: Transform, data: uint32[], height: int32): uint32[] {
	const width = t.width;
	const packedWidth = subSampleSize(width, t.bits);
	const bitsPerPixel = 8 >> t.bits;
	const mask: uint32 = ((1 << bitsPerPixel) - 1) as uint32;
	const inByte = (1 << t.bits) - 1;
	const out: uint32[] = new Array<uint32>(width * height);
	for (let y: int32 = 0; y < height; y++) {
		for (let x: int32 = 0; x < width; x++) {
			const packed = (data[y * packedWidth + (x >> t.bits)] >> 8) & 0xFF;
			const shift = ((x & inByte) * bitsPerPixel) as uint32;
			out[y * width + x] = t.data[((packed >> shift) & mask) as int32];
		}
	}
	return out;
}
