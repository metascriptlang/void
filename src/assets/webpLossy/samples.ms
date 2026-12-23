// The buffer a macroblock is rebuilt in, BPS bytes to a row: its luma and its two chromas, each
// with the row above and the column to the left. And what a sample is held to.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

export const BPS: int32 = 32;
export const Y_OFF: int32 = BPS + 8;
export const U_OFF: int32 = Y_OFF + BPS * 16 + BPS;
export const V_OFF: int32 = U_OFF + 16;
export const WORK_SIZE: int32 = BPS * 26;

// (int16_t) of an int.
@inline
export function wrapShort(value: int32): int32 {
	return ((value & 0xFFFF) ^ 0x8000) - 0x8000;
}

@inline
export function clip8(v: int32): int32 {
	return v < 0 ? 0 : v > 255 ? 255 : v;
}

@inline
export function copySamples(
	dst: uint8[], to: int32, src: uint8[], from: int32, count: int32,
): void {
	for (let i: int32 = 0; i < count; i++) { dst[to + i] = src[from + i]; }
}
