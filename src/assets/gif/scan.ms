import { isGif } from "../imageTypes";

export struct GifScan {
	width: int32;
	height: int32;
	frameCount: int32;
}

export enum GifScanError {
	Undecodable,
	Disposal3,
}

const GIF_SCAN_MAX_FRAMES: int32 = 0xFFFFFFF;

function skipSubBlocks(b: Readonly<Span<uint8>>, n: int64, start: int64): int64 {
	let i = start;
	while (true) {
		if (i >= n) { return -1; }
		const size = b[i as int32] as int64;
		i++;
		if (size == 0) { return i; }
		i += size;
		if (i > n) { return -1; }
	}
}

// What a GIF holds before stb_image decodes it: its canvas, its frame count, and a disposal
// method 3 on a frame past the first, which stb_image answers by reading before its buffer.
export function gifScan(bytes: Readonly<Span<uint8>>): Result<GifScan, GifScanError> {
	const b = bytes;
	const n = b.length as int64;
	if (n < 13 || !isGif(b)) { return Result.err(GifScanError.Undecodable); }
	const width = (b[6] as int32) | ((b[7] as int32) << 8);
	const height = (b[8] as int32) | ((b[9] as int32) << 8);
	let i: int64 = 13;
	if (((b[10] as int32) & 0x80) != 0) { i += (3 as int64) << (((b[10] as int64) & 7) + 1); }
	let frames: int64 = 0;
	let restoringFrame: int64 = -1;
	let disposal: int32 = 0;
	while (i < n) {
		const tag = b[i as int32] as int32;
		i++;
		if (tag == 0x3B) {
			if (frames == 0 || width == 0 || height == 0) { return Result.err(GifScanError.Undecodable); }
			if (restoringFrame >= 0) { return Result.err(GifScanError.Disposal3); }
			if (frames > (GIF_SCAN_MAX_FRAMES as int64)) { return Result.err(GifScanError.Undecodable); }
			return Result.ok({ width: width, height: height, frameCount: frames as int32 });
		}
		if (tag == 0x21) {
			if (i + 1 >= n) { return Result.err(GifScanError.Undecodable); }
			const label = b[i as int32] as int32;
			i++;
			if (label == 0xF9) {
				if (i + 2 >= n) { return Result.err(GifScanError.Undecodable); }
				disposal = ((b[(i + 1) as int32] as int32) >> 2) & 7;
			}
			i = skipSubBlocks(b, n, i);
		} else if (tag == 0x2C) {
			if (i + 9 >= n) { return Result.err(GifScanError.Undecodable); }
			const packed = b[(i + 8) as int32] as int32;
			i += 9;
			if ((packed & 0x80) != 0) { i += (3 as int64) << (((packed & 7) as int64) + 1); }
			i++;
			if (i >= n) { return Result.err(GifScanError.Undecodable); }
			i = skipSubBlocks(b, n, i);
			if (disposal == 3 && frames >= 1 && restoringFrame < 0) { restoringFrame = frames; }
			frames++;
		} else {
			return Result.err(GifScanError.Undecodable);
		}
		if (i < 0) { return Result.err(GifScanError.Undecodable); }
	}
	return Result.err(GifScanError.Undecodable);
}
