// How a colour texture's bytes hold a texel, for the reads of a shader and the writes of a draw.
import { Buffer } from "std/core/buffer";
import { GPUTextureFormat } from "../types.ms";
import { floatAt } from "../dummy/bytes.ms";

export enum Texels {
	Unknown,
	Unorm8,
	// Unorm8 with blue first.
	Blue8,
	Srgb8,
	Half,
	Float32,
	// Red, green and blue of 10 bits, alpha of 2.
	Unorm10,
	// Red and green of 11 bits and blue of 10, floats without a sign.
	Small11,
	Words32,
}

export struct TexelLayout {
	texels: Texels;
	channels: int32;
	bytes: int32;
}

function laidOut(texels: Texels, channels: int32, bytes: int32): TexelLayout {
	return { texels, channels, bytes };
}

export function texelLayout(format: GPUTextureFormat): TexelLayout {
	return match (format) {
		"r8unorm" => laidOut(Texels.Unorm8, 1, 1),
		"rg8unorm" => laidOut(Texels.Unorm8, 2, 2),
		"rgba8unorm" => laidOut(Texels.Unorm8, 4, 4),
		"bgra8unorm" => laidOut(Texels.Blue8, 4, 4),
		"rgba8unorm-srgb" => laidOut(Texels.Srgb8, 4, 4),
		"r16float" => laidOut(Texels.Half, 1, 2),
		"rg16float" => laidOut(Texels.Half, 2, 4),
		"rgba16float" => laidOut(Texels.Half, 4, 8),
		"r32float" => laidOut(Texels.Float32, 1, 4),
		"rg32float" => laidOut(Texels.Float32, 2, 8),
		"rgba32float" => laidOut(Texels.Float32, 4, 16),
		"rgb10a2unorm" => laidOut(Texels.Unorm10, 4, 4),
		"rg11b10ufloat" => laidOut(Texels.Small11, 3, 4),
		"r32uint" => laidOut(Texels.Words32, 1, 4),
		"rgba32uint" => laidOut(Texels.Words32, 4, 16),
		_ => laidOut(Texels.Unknown, 0, 0),
	};
}

export function isDrawable(format: GPUTextureFormat): boolean {
	const texels = texelLayout(format).texels;
	return texels != Texels.Unknown && texels != Texels.Words32 && texels != Texels.Srgb8;
}

// Whether a target holds 0 to 1 alone, so a colour is held to that before it is blended.
export function isNormalised(texels: Texels): boolean {
	return texels == Texels.Unorm8 || texels == Texels.Blue8 || texels == Texels.Unorm10;
}

const scratch = Buffer.alloc(4);

export function wordAt(source: Readonly<Span<uint8>>, at: int32): uint32 {
	return (
		(source[at] as uint32) |
		((source[at + 1] as uint32) << 8) |
		((source[at + 2] as uint32) << 16) |
		((source[at + 3] as uint32) << 24)
	);
}

function putWord(to: Span<uint8>, at: int32, word: uint32, bytes: int32): void {
	for (let i = 0; i < bytes; i++) {
		to[at + i] = ((word >> ((i * 8) as uint32)) & 0xFF) as uint8;
	}
}

function bitsOf(value: float32): uint32 {
	scratch.writeFloatLE(value as float64, 0);
	return scratch.readUInt32LE(0) as uint32;
}

// A float of 5 exponent bits and `mantissa` more, without a sign.
function smallFloat(bits: uint32, mantissa: uint32): float32 {
	const one = 1 << (mantissa as int32);
	const part = (bits & ((one - 1) as uint32)) as float64 / (one as float64);
	const exponent = ((bits >> mantissa) & 31) as int32;
	if (exponent == 31) {
		return (part == 0.0 ? Infinity : NaN) as float32;
	}
	return (
		exponent == 0
			? part * Math.pow(2.0, -14.0)
			: (1.0 + part) * Math.pow(2.0, (exponent - 15) as float64)
	) as float32;
}

// The nearest of those floats to one not below 0; past the largest it is infinity.
function smallBits(value: float32, mantissa: uint32): uint32 {
	const infinity: uint32 = (31 as uint32) << mantissa;
	if (value != value) {
		return infinity | 1;
	}
	if (!(value > 0.0)) {
		return 0;
	}
	const bits = bitsOf(value);
	const exponent = (((bits >> 23) & 255) as int32) - 112;
	if (exponent >= 31) {
		return infinity;
	}
	const one = Math.pow(2.0, mantissa as float64);
	if (exponent <= 0) {
		return Math.floor((value as float64) * 16384.0 * one + 0.5) as uint32;
	}
	const cut: uint32 = 23 - mantissa;
	const half: uint32 = (1 as uint32) << (cut - 1);
	return (((exponent as uint32) << 23) + (bits & 8388607) + half) >> cut;
}

export function halfAt(source: Readonly<Span<uint8>>, at: int32): float32 {
	const bits = (source[at] as uint32) | ((source[at + 1] as uint32) << 8);
	const size = smallFloat(bits & 32767, 10);
	return bits >= 32768 ? -size : size;
}

function halfBits(value: float32): uint32 {
	return value < 0.0 ? 32768 | smallBits(-value, 10) : smallBits(value, 10);
}

function linear(value: float32): float32 {
	return (value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4)) as float32;
}

// The texel at `at`; a channel the format lacks is 0, and alpha 1.
export function readTexel(
	to: Span<float32>,
	source: Readonly<Span<uint8>>,
	at: int32,
	layout: TexelLayout,
): void {
	to[0] = 0.0;
	to[1] = 0.0;
	to[2] = 0.0;
	to[3] = 1.0;
	if (layout.texels == Texels.Unorm10) {
		const word = wordAt(source, at);
		for (let c = 0; c < 3; c++) {
			to[c] = ((word >> ((c * 10) as uint32)) & 1023) as float32 / 1023.0;
		}
		to[3] = (word >> 30) as float32 / 3.0;
		return;
	}
	if (layout.texels == Texels.Small11) {
		const word = wordAt(source, at);
		to[0] = smallFloat(word & 2047, 6);
		to[1] = smallFloat((word >> 11) & 2047, 6);
		to[2] = smallFloat(word >> 22, 5);
		return;
	}
	for (let c = 0; c < layout.channels; c++) {
		to[c] = match (layout.texels) {
			Texels.Half => halfAt(source, at + c * 2),
			Texels.Float32 => floatAt(source, at + c * 4),
			Texels.Blue8 => source[at + (c < 3 ? 2 - c : c)] as float32 / 255.0,
			Texels.Srgb8 => c < 3
				? linear(source[at + c] as float32 / 255.0)
				: source[at + c] as float32 / 255.0,
			_ => source[at + c] as float32 / 255.0,
		};
	}
}

function steps(value: float32, most: float32): uint32 {
	const scaled: float32 = value * most + 0.5;
	return scaled > 0.0 ? (scaled < most ? scaled : most) as uint32 : 0;
}

// Writes the channels of `mask`; the others keep what they hold.
export function writeTexel(
	to: Span<uint8>,
	at: int32,
	layout: TexelLayout,
	color: Readonly<Span<float32>>,
	mask: int32,
): void {
	if (layout.texels == Texels.Unorm10 || layout.texels == Texels.Small11) {
		let word = wordAt(to, at);
		const tenths = layout.texels == Texels.Unorm10;
		for (let c = 0; c < layout.channels; c++) {
			if ((mask & (1 << c)) == 0) {
				continue;
			}
			const shift: uint32 = tenths ? (c * 10) as uint32 : (c * 11) as uint32;
			const width: uint32 = tenths ? c == 3 ? 2 : 10 : c == 2 ? 10 : 11;
			const full: uint32 = ((1 as uint32) << width) - 1;
			const bits = tenths ? steps(color[c], full as float32) : smallBits(color[c], width - 5);
			word = (word & ~(full << shift)) | (bits << shift);
		}
		putWord(to, at, word, 4);
		return;
	}
	for (let c = 0; c < layout.channels; c++) {
		if ((mask & (1 << c)) == 0) {
			continue;
		}
		match (layout.texels) {
			Texels.Half => putWord(to, at + c * 2, halfBits(color[c]), 2),
			Texels.Float32 => putWord(to, at + c * 4, bitsOf(color[c]), 4),
			Texels.Blue8 => {
				to[at + (c < 3 ? 2 - c : c)] = steps(color[c], 255.0) as uint8;
			},
			_ => {
				to[at + c] = steps(color[c], 255.0) as uint8;
			},
		};
	}
}
