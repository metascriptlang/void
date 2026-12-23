// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { zeros8 } from "../stbCommon";
import { LosslessDecoder } from "./decoder";
import { decodeArgb } from "./pixels";
import { clip8 } from "./transforms";

// By their number in the chunk.
enum AlphaFilter {
	None,
	Horizontal,
	Vertical,
	Gradient,
}

const ALPHA_FILTERS: readonly AlphaFilter[] = [
	AlphaFilter.None, AlphaFilter.Horizontal, AlphaFilter.Vertical, AlphaFilter.Gradient,
];

function undoAlphaFilter(plane: uint8[], width: int32, filter: AlphaFilter): void {
	if (filter == AlphaFilter.None) { return; }
	for (let at: int32 = 1; at < plane.length; at++) {
		const firstRow = at < width;
		const firstColumn = at % width == 0;
		const left = firstColumn ? 0 : plane[at - 1] as int32;
		const top = firstRow ? 0 : plane[at - width] as int32;
		let prediction = left;
		if (!firstRow && (firstColumn || filter == AlphaFilter.Vertical)) {
			prediction = top;
		} else if (!firstRow && filter == AlphaFilter.Gradient) {
			prediction = clip8(left + top - (plane[at - width - 1] as int32)) as int32;
		}
		plane[at] = (((plane[at] as int32) + prediction) & 0xFF) as uint8;
	}
}

// An ALPH chunk in bytes[start, start + size): one alpha byte per pixel.
export function decodeAlphaPlane(
	bytes: uint8[], start: int32, size: int32, width: int32, height: int32,
): Result<uint8[], string> {
	if (size <= 1) { return Result.err("truncated WebP alpha"); }
	const header = bytes[start] as int32;
	const compression = header & 3;
	const preprocessing = (header >> 4) & 3;
	if (compression > 1 || preprocessing > 1 || header >> 6 != 0) {
		return Result.err("bad WebP alpha header");
	}
	const count = width * height;
	const plane = zeros8(count);
	if (compression == 0) {
		if (size - 1 < count) { return Result.err("truncated WebP alpha"); }
		for (let i: int32 = 0; i < count; i++) { plane[i] = bytes[start + 1 + i]; }
	} else {
		const d = new LosslessDecoder(bytes, start + 1, size - 1);
		const argb = try d.decodeArgb(width, height);
		for (let i: int32 = 0; i < count; i++) { plane[i] = ((argb[i] >> 8) & 0xFF) as uint8; }
	}
	undoAlphaFilter(plane, width, ALPHA_FILTERS[(header >> 2) & 3]);
	return Result.ok(plane);
}
