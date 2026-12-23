// RFC 6386 §12.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { Prediction } from "./decoder";
import { BPS, clip8 } from "./samples";

function fillBlock(dst: uint8[], at: int32, size: int32, value: int32): void {
	const v = value as uint8;
	for (let y: int32 = 0; y < size; y++) {
		const row = at + y * BPS;
		for (let x: int32 = 0; x < size; x++) { dst[row + x] = v; }
	}
}

function predictTrueMotion(dst: uint8[], at: int32, size: int32): void {
	const top = at - BPS;
	const corner = dst[top - 1] as int32;
	for (let y: int32 = 0; y < size; y++) {
		const row = at + y * BPS;
		const delta = (dst[row - 1] as int32) - corner;
		for (let x: int32 = 0; x < size; x++) {
			dst[row + x] = clip8((dst[top + x] as int32) + delta) as uint8;
		}
	}
}

// A sample outside the picture stays out of the mean.
function predictDc(dst: uint8[], at: int32, size: int32, hasLeft: boolean, hasTop: boolean): void {
	if (!hasLeft && !hasTop) {
		fillBlock(dst, at, size, 0x80);
		return;
	}
	let sum: int32 = 0;
	for (let i: int32 = 0; i < size; i++) {
		if (hasTop) { sum += dst[at - BPS + i] as int32; }
		if (hasLeft) { sum += dst[at - 1 + i * BPS] as int32; }
	}
	const count = hasLeft && hasTop ? 2 * size : size;
	fillBlock(dst, at, size, (sum + count / 2) / count);
}

// A macroblock of luma (16) or chroma (8).
export function predictBlock(
	dst: uint8[], at: int32, size: int32, mode: Prediction, hasLeft: boolean, hasTop: boolean,
): void {
	match (mode) {
		Prediction.TrueMotion => predictTrueMotion(dst, at, size),
		Prediction.Vertical => {
			for (let y: int32 = 0; y < size; y++) {
				const row = at + y * BPS;
				for (let x: int32 = 0; x < size; x++) { dst[row + x] = dst[at - BPS + x]; }
			}
		},
		Prediction.Horizontal => {
			for (let y: int32 = 0; y < size; y++) {
				const row = at + y * BPS;
				const v = dst[row - 1];
				for (let x: int32 = 0; x < size; x++) { dst[row + x] = v; }
			}
		},
		_ => predictDc(dst, at, size, hasLeft, hasTop),
	};
}

function avg3(a: int32, b: int32, c: int32): uint8 {
	return ((a + 2 * b + c + 2) >> 2) as uint8;
}

function avg2(a: int32, b: int32): uint8 {
	return ((a + b + 1) >> 1) as uint8;
}

// The 4x4 predictors, named as in RFC 6386 §12.3: a..h the row above, i..l the left column, x the
// corner; r0 to r3 are the rows.
@inline
function above(dst: uint8[], r0: int32, n: int32): int32 {
	return dst[r0 - BPS + n] as int32;
}

@inline
function left(dst: uint8[], r0: int32, n: int32): int32 {
	return dst[r0 + n * BPS - 1] as int32;
}

function predictMean4(dst: uint8[], r0: int32): void {
	let sum: int32 = 4;
	for (let n: int32 = 0; n < 4; n++) { sum += above(dst, r0, n) + left(dst, r0, n); }
	fillBlock(dst, r0, 4, sum >> 3);
}

function predictVertical4(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const e = above(dst, r0, 4);
	const v0 = avg3(x, a, b);
	const v1 = avg3(a, b, c);
	const v2 = avg3(b, c, d);
	const v3 = avg3(c, d, e);
	for (let row = r0; row <= r3; row += BPS) {
		dst[row] = v0;
		dst[row + 1] = v1;
		dst[row + 2] = v2;
		dst[row + 3] = v3;
	}
}

function predictHorizontal4(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const l = left(dst, r0, 3);
	const v0 = avg3(x, i, j);
	const v1 = avg3(i, j, k);
	const v2 = avg3(j, k, l);
	const v3 = avg3(k, l, l);
	for (let n: int32 = 0; n < 4; n++) {
		dst[r0 + n] = v0;
		dst[r1 + n] = v1;
		dst[r2 + n] = v2;
		dst[r3 + n] = v3;
	}
}

function predictRightDown(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const l = left(dst, r0, 3);
	dst[r3] = avg3(j, k, l);
	const v1 = avg3(i, j, k);
	dst[r3 + 1] = v1;
	dst[r2] = v1;
	const v2 = avg3(x, i, j);
	dst[r3 + 2] = v2;
	dst[r2 + 1] = v2;
	dst[r1] = v2;
	const v3 = avg3(a, x, i);
	dst[r3 + 3] = v3;
	dst[r2 + 2] = v3;
	dst[r1 + 1] = v3;
	dst[r0] = v3;
	const v4 = avg3(b, a, x);
	dst[r2 + 3] = v4;
	dst[r1 + 2] = v4;
	dst[r0 + 1] = v4;
	const v5 = avg3(c, b, a);
	dst[r1 + 3] = v5;
	dst[r0 + 2] = v5;
	dst[r0 + 3] = avg3(d, c, b);
}

function predictVerticalRight(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const v0 = avg2(x, a);
	dst[r0] = v0;
	dst[r2 + 1] = v0;
	const v1 = avg2(a, b);
	dst[r0 + 1] = v1;
	dst[r2 + 2] = v1;
	const v2 = avg2(b, c);
	dst[r0 + 2] = v2;
	dst[r2 + 3] = v2;
	dst[r0 + 3] = avg2(c, d);
	dst[r3] = avg3(k, j, i);
	dst[r2] = avg3(j, i, x);
	const v3 = avg3(i, x, a);
	dst[r1] = v3;
	dst[r3 + 1] = v3;
	const v4 = avg3(x, a, b);
	dst[r1 + 1] = v4;
	dst[r3 + 2] = v4;
	const v5 = avg3(a, b, c);
	dst[r1 + 2] = v5;
	dst[r3 + 3] = v5;
	dst[r1 + 3] = avg3(b, c, d);
}

function predictLeftDown(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const e = above(dst, r0, 4);
	const f = above(dst, r0, 5);
	const g = above(dst, r0, 6);
	const h = above(dst, r0, 7);
	dst[r0] = avg3(a, b, c);
	const v1 = avg3(b, c, d);
	dst[r0 + 1] = v1;
	dst[r1] = v1;
	const v2 = avg3(c, d, e);
	dst[r0 + 2] = v2;
	dst[r1 + 1] = v2;
	dst[r2] = v2;
	const v3 = avg3(d, e, f);
	dst[r0 + 3] = v3;
	dst[r1 + 2] = v3;
	dst[r2 + 1] = v3;
	dst[r3] = v3;
	const v4 = avg3(e, f, g);
	dst[r1 + 3] = v4;
	dst[r2 + 2] = v4;
	dst[r3 + 1] = v4;
	const v5 = avg3(f, g, h);
	dst[r2 + 3] = v5;
	dst[r3 + 2] = v5;
	dst[r3 + 3] = avg3(g, h, h);
}

function predictVerticalLeft(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const d = above(dst, r0, 3);
	const e = above(dst, r0, 4);
	const f = above(dst, r0, 5);
	const g = above(dst, r0, 6);
	const h = above(dst, r0, 7);
	dst[r0] = avg2(a, b);
	const v0 = avg2(b, c);
	dst[r0 + 1] = v0;
	dst[r2] = v0;
	const v1 = avg2(c, d);
	dst[r0 + 2] = v1;
	dst[r2 + 1] = v1;
	const v2 = avg2(d, e);
	dst[r0 + 3] = v2;
	dst[r2 + 2] = v2;
	dst[r1] = avg3(a, b, c);
	const v3 = avg3(b, c, d);
	dst[r1 + 1] = v3;
	dst[r3] = v3;
	const v4 = avg3(c, d, e);
	dst[r1 + 2] = v4;
	dst[r3 + 1] = v4;
	const v5 = avg3(d, e, f);
	dst[r1 + 3] = v5;
	dst[r3 + 2] = v5;
	dst[r2 + 3] = avg3(e, f, g);
	dst[r3 + 3] = avg3(f, g, h);
}

function predictHorizontalDown(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const x = above(dst, r0, -1);
	const a = above(dst, r0, 0);
	const b = above(dst, r0, 1);
	const c = above(dst, r0, 2);
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const l = left(dst, r0, 3);
	const v0 = avg2(i, x);
	dst[r0] = v0;
	dst[r1 + 2] = v0;
	const v1 = avg2(j, i);
	dst[r1] = v1;
	dst[r2 + 2] = v1;
	const v2 = avg2(k, j);
	dst[r2] = v2;
	dst[r3 + 2] = v2;
	dst[r3] = avg2(l, k);
	dst[r0 + 3] = avg3(a, b, c);
	dst[r0 + 2] = avg3(x, a, b);
	const v3 = avg3(i, x, a);
	dst[r0 + 1] = v3;
	dst[r1 + 3] = v3;
	const v4 = avg3(j, i, x);
	dst[r1 + 1] = v4;
	dst[r2 + 3] = v4;
	const v5 = avg3(k, j, i);
	dst[r2 + 1] = v5;
	dst[r3 + 3] = v5;
	dst[r3 + 1] = avg3(l, k, j);
}

function predictHorizontalUp(dst: uint8[], r0: int32): void {
	const r1 = r0 + BPS;
	const r2 = r1 + BPS;
	const r3 = r2 + BPS;
	const i = left(dst, r0, 0);
	const j = left(dst, r0, 1);
	const k = left(dst, r0, 2);
	const l = left(dst, r0, 3);
	dst[r0] = avg2(i, j);
	const v0 = avg2(j, k);
	dst[r0 + 2] = v0;
	dst[r1] = v0;
	const v1 = avg2(k, l);
	dst[r1 + 2] = v1;
	dst[r2] = v1;
	dst[r0 + 1] = avg3(i, j, k);
	const v2 = avg3(j, k, l);
	dst[r0 + 3] = v2;
	dst[r1 + 1] = v2;
	const v3 = avg3(k, l, l);
	dst[r1 + 3] = v3;
	dst[r2 + 1] = v3;
	const last = l as uint8;
	dst[r2 + 2] = last;
	dst[r2 + 3] = last;
	for (let n: int32 = 0; n < 4; n++) { dst[r3 + n] = last; }
}

export function predict4x4(dst: uint8[], r0: int32, mode: Prediction): void {
	match (mode) {
		Prediction.Dc => predictMean4(dst, r0),
		Prediction.TrueMotion => predictTrueMotion(dst, r0, 4),
		Prediction.Vertical => predictVertical4(dst, r0),
		Prediction.Horizontal => predictHorizontal4(dst, r0),
		Prediction.RightDown => predictRightDown(dst, r0),
		Prediction.VerticalRight => predictVerticalRight(dst, r0),
		Prediction.LeftDown => predictLeftDown(dst, r0),
		Prediction.VerticalLeft => predictVerticalLeft(dst, r0),
		Prediction.HorizontalDown => predictHorizontalDown(dst, r0),
		Prediction.HorizontalUp => predictHorizontalUp(dst, r0),
	};
}
