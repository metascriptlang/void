// What one chunk of an OpenEXR file holds, for the decoders of its compressions.

import { uint16At } from "./littleEndian";

export enum ExrSample { Uint, Half, Float }

// By their number in a file.
export const EXR_SAMPLES: readonly ExrSample[] = [ExrSample.Uint, ExrSample.Half, ExrSample.Float];

// One channel's samples in a chunk, row after row, from `start` in the chunk's words. A channel may
// have a sample at every other column or row only.
export struct ExrPlane {
	name: string;
	sample: ExrSample;
	// pLinear: B44 keeps the logarithm of its samples, and DWA keeps them as they are.
	linear: boolean;
	acrossEvery: int32;
	downEvery: int32;
	width: int32;
	height: int32;
	start: int32;
}

// A decoder answers `words` 16-bit words, the planes one after another; a float and a uint are two
// words, the low one first. `top` is counted from the first row of the picture.
export struct ExrChunk {
	planes: Vec<ExrPlane>;
	top: int32;
	lines: int32;
	words: int32;
}

export const BROKEN_CHUNK = "a block of its pixels is broken";

export function wordsEach(sample: ExrSample): int32 { return sample == ExrSample.Half ? 1 : 2; }

// How many of `count` positions from `from` on are multiples of `every`.
export function samplesIn(every: int32, from: int32, count: int32): int32 {
	return (from + count + every - 1) / every - (from + every - 1) / every;
}

// The row of a plane that holds picture row `y`, or -1 when the channel has no sample there.
@inline
export function planeRow(every: int32, top: int32, y: int32): int32 {
	return y % every != 0 ? -1 : y / every - (top + every - 1) / every;
}

// `count` little-endian words of `bytes`, from `at` on, into `words`.
export function copyWords(
	bytes: Readonly<Span<uint8>>, at: int32, words: Span<uint16>, to: int32, count: int32,
): void {
	for (let i: int32 = 0; i < count; i++) { words[to + i] = uint16At(bytes, at + i * 2) as uint16; }
}
