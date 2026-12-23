// Void Asset — the VP8L decoder: libwebp's lossless path (Huffman groups, LZ77, colour cache and the
// four inverse transforms) and the ALPH plane that carries a lossy image's alpha, alike on every
// target. libwebp keeps a window of rows; this keeps the whole image.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { Pixels } from "./imageTypes";
import { ended, readBits } from "./webpLossless/bitReader";
import { LosslessDecoder } from "./webpLossless/decoder";
import { decodeArgb } from "./webpLossless/pixels";
export { decodeAlphaPlane } from "./webpLossless/alphaPlane";

const MAGIC: int32 = 0x2F;

// VP8LDecodeImage: the stream in bytes[start, start + size).
export function decodeVp8l(bytes: uint8[], start: int32, size: int32): Result<Pixels, string> {
	const d = new LosslessDecoder(bytes, start, size);
	if (d.br.readBits(8) != MAGIC) { return Result.err("bad VP8L signature"); }
	const width = d.br.readBits(14) + 1;
	const height = d.br.readBits(14) + 1;
	d.br.readBits(1);
	if (d.br.readBits(3) != 0) { return Result.err("unknown VP8L version"); }
	if (d.br.ended()) { return Result.err("truncated VP8L header"); }
	let pixels = try d.decodeArgb(width, height);
	for (let i: int32 = 0; i < pixels.length; i++) {
		const argb = pixels[i];
		pixels[i] = (argb & 0xFF00FF00) | ((argb >> 16) & 0xFF) | ((argb & 0xFF) << 16);
	}
	return Result.ok({ pixels: move pixels, width: width, height: height });
}
