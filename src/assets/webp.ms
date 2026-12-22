// Void Asset — the WebP container: libwebp's RIFF, VP8X and chunk walk down to the image
// bitstream and its alpha. An animation is refused, as WebPDecode refuses it.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { Pixels } from "./imageTypes";
import { decodeAlphaPlane, decodeVp8l } from "./webpLossless";
import { decodeVp8 } from "./webpLossy";

const TAG_SIZE: int32 = 4;
const CHUNK_HEADER_SIZE: int32 = 8;
const RIFF_HEADER_SIZE: int32 = 12;
const VP8X_CHUNK_SIZE: int32 = 10;
const ANIMATION_FLAG: int32 = 2;
const MAX_CHUNK_PAYLOAD: int64 = 4294967286;
const MAX_IMAGE_AREA: int64 = 4294967296;

function le24(bytes: uint8[], at: int32): int32 {
	return (bytes[at] as int32) | ((bytes[at + 1] as int32) << 8) | ((bytes[at + 2] as int32) << 16);
}

function le32(bytes: uint8[], at: int32): int64 {
	return (le24(bytes, at) as int64) + (bytes[at + 3] as int64) * 16777216;
}

function hasTag(bytes: uint8[], at: int32, tag: string): boolean {
	for (let i: int32 = 0; i < TAG_SIZE; i++) {
		if ((bytes[at + i] as int32) != tag.charCodeAt(i)) { return false; }
	}
	return true;
}

// WebPDecodeRGBA for a file that starts with RIFF and WEBP.
export function decodeWebp(file: Readonly<Span<uint8>>): Result<Pixels, string> {
	const bytes: uint8[] = file.slice();
	const length = bytes.length;
	if (length < RIFF_HEADER_SIZE + CHUNK_HEADER_SIZE) { return Result.err("truncated WebP"); }
	const riffSize = le32(bytes, TAG_SIZE);
	if (riffSize < TAG_SIZE + CHUNK_HEADER_SIZE || riffSize > MAX_CHUNK_PAYLOAD) {
		return Result.err("bad RIFF size");
	}
	if (riffSize > length - CHUNK_HEADER_SIZE) { return Result.err("truncated WebP"); }

	let at = RIFF_HEADER_SIZE;
	let canvasWidth: int32 = 0;
	let canvasHeight: int32 = 0;
	let alphaStart: int32 = -1;
	let alphaSize: int32 = 0;
	const extended = hasTag(bytes, at, "VP8X");
	if (extended) {
		if (le32(bytes, at + TAG_SIZE) != VP8X_CHUNK_SIZE) { return Result.err("bad VP8X size"); }
		if (length - at < CHUNK_HEADER_SIZE + VP8X_CHUNK_SIZE) { return Result.err("truncated VP8X"); }
		if (((bytes[at + 8] as int32) & ANIMATION_FLAG) != 0) {
			return Result.err("an animated WebP is not a still image");
		}
		canvasWidth = 1 + le24(bytes, at + 12);
		canvasHeight = 1 + le24(bytes, at + 15);
		if ((canvasWidth as int64) * (canvasHeight as int64) >= MAX_IMAGE_AREA) {
			return Result.err("WebP canvas too large");
		}
		at += CHUNK_HEADER_SIZE + VP8X_CHUNK_SIZE;
		let total: int64 = TAG_SIZE + CHUNK_HEADER_SIZE + VP8X_CHUNK_SIZE;
		while (true) {
			if (length - at < CHUNK_HEADER_SIZE) { return Result.err("WebP without an image chunk"); }
			const size = le32(bytes, at + TAG_SIZE);
			if (size > MAX_CHUNK_PAYLOAD) { return Result.err("bad WebP chunk size"); }
			const padded = CHUNK_HEADER_SIZE + size + (size & 1);
			total += padded;
			if (total > riffSize) { return Result.err("bad WebP chunk size"); }
			if (hasTag(bytes, at, "VP8 ") || hasTag(bytes, at, "VP8L")) { break; }
			if (length - at < padded) { return Result.err("truncated WebP chunk"); }
			if (hasTag(bytes, at, "ALPH")) {
				alphaStart = at + CHUNK_HEADER_SIZE;
				alphaSize = size as int32;
			}
			at += padded as int32;
		}
	}

	const lossless = hasTag(bytes, at, "VP8L");
	if (!lossless && !hasTag(bytes, at, "VP8 ")) { return Result.err("WebP without an image chunk"); }
	const size = le32(bytes, at + TAG_SIZE);
	if (size > riffSize - (TAG_SIZE + CHUNK_HEADER_SIZE) || size > length - at - CHUNK_HEADER_SIZE) {
		return Result.err("bad WebP image chunk size");
	}
	const start = at + CHUNK_HEADER_SIZE;
	let image = try lossless
		? decodeVp8l(bytes, start, size as int32)
		: decodeVp8(bytes, start, size as int32);
	if (extended && (image.width != canvasWidth || image.height != canvasHeight)) {
		return Result.err("WebP canvas and image differ in size");
	}
	if (!lossless && alphaStart >= 0) {
		const alpha = try decodeAlphaPlane(bytes, alphaStart, alphaSize, image.width, image.height);
		for (let i: int32 = 0; i < alpha.length; i++) {
			image.pixels[i] = (image.pixels[i] & 0x00FFFFFF) | ((alpha[i] as uint32) << 24);
		}
	}
	return Result.ok(move image);
}
