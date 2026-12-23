// RFC 6386 §14.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { FrameDecoder } from "./decoder";
import { BPS, clip8, wrapShort } from "./samples";

// (a * factor) >> 16 of C's 32-bit product, which wraps for what only a hostile file holds.
function mulHigh(a: int32, factor: int32): int32 {
	if (a >= -60000 && a <= 60000) { return (a * factor) >> 16; }
	const low = (((a & 0xFFFF) as uint32) * (factor as uint32)) >> 16;
	return wrapShort((a >> 16) * factor + (low as int32));
}

function mul1(a: int32): int32 {
	return mulHigh(a, 20091) + a;
}

function mul2(a: int32): int32 {
	return mulHigh(a, 35468);
}

function add(dst: uint8[], at: int32, v: int32): void {
	dst[at] = clip8((dst[at] as int32) + (v >> 3)) as uint8;
}

function addRow(dst: uint8[], at: int32, dc: int32, d: int32, c: int32): void {
	add(dst, at, dc + d);
	add(dst, at + 1, dc + c);
	add(dst, at + 2, dc - c);
	add(dst, at + 3, dc - d);
}

function transformFull(input: int32[], i: int32, tmp: int32[], dst: uint8[], at: int32): void {
	for (let n: int32 = 0; n < 4; n++) {
		const s = i + n;
		const a = input[s] + input[s + 8];
		const b = input[s] - input[s + 8];
		const c = mul2(input[s + 4]) - mul1(input[s + 12]);
		const d = mul1(input[s + 4]) + mul2(input[s + 12]);
		const t = 4 * n;
		tmp[t] = a + d;
		tmp[t + 1] = b + c;
		tmp[t + 2] = b - c;
		tmp[t + 3] = a - d;
	}
	for (let n: int32 = 0; n < 4; n++) {
		const dc = tmp[n] + 4;
		const a = dc + tmp[n + 8];
		const b = dc - tmp[n + 8];
		const c = mul2(tmp[n + 4]) - mul1(tmp[n + 12]);
		const d = mul1(tmp[n + 4]) + mul2(tmp[n + 12]);
		const o = at + n * BPS;
		add(dst, o, a + d);
		add(dst, o + 1, b + c);
		add(dst, o + 2, b - c);
		add(dst, o + 3, a - d);
	}
}

function transformAc3(input: int32[], i: int32, dst: uint8[], at: int32): void {
	const a = input[i] + 4;
	const c4 = mul2(input[i + 4]);
	const d4 = mul1(input[i + 4]);
	const c1 = mul2(input[i + 1]);
	const d1 = mul1(input[i + 1]);
	addRow(dst, at, a + d4, d1, c1);
	addRow(dst, at + BPS, a + c4, d1, c1);
	addRow(dst, at + 2 * BPS, a - c4, d1, c1);
	addRow(dst, at + 3 * BPS, a - d4, d1, c1);
}

function transformDc(input: int32[], i: int32, dst: uint8[], at: int32): void {
	const dc = input[i] + 4;
	for (let y: int32 = 0; y < 4; y++) { addRow(dst, at + y * BPS, dc, 0, 0); }
}

export function transformBlock(this d: FrameDecoder, code: uint32, i: int32, at: int32): void {
	if (code == 3) {
		transformFull(d.coeffs, i, d.whtScratch, d.work, at);
	} else if (code == 2) {
		transformAc3(d.coeffs, i, d.work, at);
	} else if (code == 1) {
		transformDc(d.coeffs, i, d.work, at);
	}
}

export function transformChroma(this d: FrameDecoder, codes: uint32, i: int32, at: int32): void {
	if ((codes & 0xFF) == 0) { return; }
	const full = (codes & 0xAA) != 0;
	for (let n: int32 = 0; n < 4; n++) {
		const block = i + 16 * n;
		const o = at + (n & 1) * 4 + (n >> 1) * 4 * BPS;
		if (full) {
			transformFull(d.coeffs, block, d.whtScratch, d.work, o);
		} else if (d.coeffs[block] != 0) {
			transformDc(d.coeffs, block, d.work, o);
		}
	}
}
