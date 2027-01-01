// How a vertex buffer's bytes hold an attribute (WebGPU "vertex formats").
import { GPUVertexFormat } from "../types.ms";
import { vertexFormatSize } from "../types/formats.ms";
import { floatAt } from "../dummy/bytes.ms";
import { stop } from "../dummy/stop";
import { halfAt, wordAt } from "./format";

enum Part {
	Unorm8,
	Snorm8,
	Uint8,
	Sint8,
	Unorm16,
	Snorm16,
	Uint16,
	Sint16,
	Half,
	Float32,
	Uint32,
	Sint32,
}

// The stage holds an attribute as float32, which has every integer up to here.
const MOST_WHOLE: uint32 = 16777216;

function partOf(format: GPUVertexFormat): Part {
	return match (format) {
		"unorm8x2" | "unorm8x4" => Part.Unorm8,
		"snorm8x2" | "snorm8x4" => Part.Snorm8,
		"uint8x2" | "uint8x4" => Part.Uint8,
		"sint8x2" | "sint8x4" => Part.Sint8,
		"unorm16x2" | "unorm16x4" => Part.Unorm16,
		"snorm16x2" | "snorm16x4" => Part.Snorm16,
		"uint16x2" | "uint16x4" => Part.Uint16,
		"sint16x2" | "sint16x4" => Part.Sint16,
		"float16x2" | "float16x4" => Part.Half,
		"float32" | "float32x2" | "float32x3" | "float32x4" => Part.Float32,
		"uint32" | "uint32x2" | "uint32x3" | "uint32x4" => Part.Uint32,
		"sint32" | "sint32x2" | "sint32x3" | "sint32x4" => Part.Sint32,
	};
}

function bytesOf(part: Part): int32 {
	return match (part) {
		Part.Unorm8 | Part.Snorm8 | Part.Uint8 | Part.Sint8 => 1,
		Part.Unorm16 | Part.Snorm16 | Part.Uint16 | Part.Sint16 | Part.Half => 2,
		Part.Float32 | Part.Uint32 | Part.Sint32 => 4,
	};
}

function whole(value: int32): float32 {
	if (value > (MOST_WHOLE as int32) || value < -(MOST_WHOLE as int32)) {
		stop(`a vertex attribute of ${value}, past the integers a float32 holds`);
	}
	return value as float32;
}

function unsignedWhole(value: uint32): float32 {
	if (value > MOST_WHOLE) {
		stop(`a vertex attribute of ${value}, past the integers a float32 holds`);
	}
	return value as float32;
}

// -128 and -127 are both -1.
function signedShare(value: int32, most: float32): float32 {
	const share: float32 = (value as float32) / most;
	return share < -1.0 ? -1.0 : share;
}

function valueAt(part: Part, bytes: Readonly<Span<uint8>>, at: int32): float32 {
	const low = bytes[at] as int32;
	const pair = bytesOf(part) == 2 ? low | ((bytes[at + 1] as int32) << 8) : 0;
	return match (part) {
		Part.Unorm8 => (low as float32) / 255.0,
		Part.Snorm8 => signedShare((low << 24) >> 24, 127.0),
		Part.Uint8 => low as float32,
		Part.Sint8 => ((low << 24) >> 24) as float32,
		Part.Unorm16 => (pair as float32) / 65535.0,
		Part.Snorm16 => signedShare((pair << 16) >> 16, 32767.0),
		Part.Uint16 => pair as float32,
		Part.Sint16 => ((pair << 16) >> 16) as float32,
		Part.Half => halfAt(bytes, at),
		Part.Float32 => floatAt(bytes, at),
		Part.Uint32 => unsignedWhole(wordAt(bytes, at)),
		Part.Sint32 => whole(wordAt(bytes, at) as int32),
	};
}

// How many lanes a format of plain floats has, which nearly every attribute is, and 0 for any other.
function floatLanes(format: GPUVertexFormat): int32 {
	return match (format) {
		"float32" => 1,"float32x2" => 2,"float32x3" => 3,"float32x4" => 4,_ => 0,
	};
}

// The attribute at `at` as WebGPU fills four lanes: 0, 0, 0, 1.
export function readAttribute(
	to: Span<float32>,
	bytes: Readonly<Span<uint8>>,
	at: int32,
	format: GPUVertexFormat,
): void {
	const floats = floatLanes(format);
	if (floats > 0) {
		for (let lane = 0; lane < 4; lane++) {
			to[lane] = lane < floats ? floatAt(bytes, at + lane * 4) : lane == 3 ? 1.0 : 0.0;
		}
		return;
	}
	const part = partOf(format);
	const step = bytesOf(part);
	const lanes = vertexFormatSize(format) / step;
	for (let lane = 0; lane < 4; lane++) {
		to[lane] = lane < lanes ? valueAt(part, bytes, at + lane * step) : lane == 3 ? 1.0 : 0.0;
	}
}
