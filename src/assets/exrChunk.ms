// What one chunk of an OpenEXR file holds, for the decoders of its compressions, and the little-endian
// numbers they read.

export enum ExrSample { Uint, Half, Float }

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

@inline
export function uint16At(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	return (bytes[at] as int32) | ((bytes[at + 1] as int32) << 8);
}

@inline
export function uint32At(bytes: Readonly<Span<uint8>>, at: int32): uint32 {
	return (uint16At(bytes, at) as uint32) | ((uint16At(bytes, at + 2) as uint32) << 16);
}

export function int32At(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	const high: int32 = uint16At(bytes, at + 2);
	return ((high ^ 0x8000) - 0x8000) * 65536 + uint16At(bytes, at);
}

// An unsigned number that has to fit an index, or -1.
export function lengthAt(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	const value: uint32 = uint32At(bytes, at);
	return value > 2147483647 ? -1 : value as int32;
}

export function longLengthAt(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	return uint32At(bytes, at + 4) == 0 ? lengthAt(bytes, at) : -1;
}
