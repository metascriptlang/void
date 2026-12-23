// Void Asset — image decoding (PNG and JPEG through stb_image's paths, WebP through libwebp's, GIF
// animations), alike on every target. A picture of floats is decoded by hdr.ms and exr.ms.

import { orientationOf, turnedUpright } from "./exif";
import { decodeGif, gifScan, GifScanError } from "./gif";
import { decodeJpeg, jpegInfo } from "./jpeg";
import { decodePng, pngInfo } from "./png";
import { decodeWebp } from "./webp";
import {
	ImageFormat, ImageError, Pixels, DecodedAnimation, imageFormatOf, isGif,
	MAX_IMAGE_SIDE, MAX_ENCODED_LENGTH, MAX_ANIMATION_BYTES, gifDelayMs,
} from "./imageTypes";
export {
	ImageFormat, ImageError, Pixels, DecodedAnimation, imageFormatOf, gifDelayMs,
} from "./imageTypes";

// STBI_MAX_DIMENSIONS.
const STB_MAX_DIMENSIONS: int32 = 1 << 24;

function packRgba(rgba: Readonly<Span<uint8>>): uint32[] {
	const count = rgba.length / 4;
	const texels: Readonly<Span<uint8>> = rgba[0..count * 4];
	let pixels: uint32[] = new Array(count);
	for (let i: int32 = 0; i < count; i++) {
		const at = i * 4;
		pixels[i] = (texels[at] as uint32) | ((texels[at + 1] as uint32) << 8)
			| ((texels[at + 2] as uint32) << 16) | ((texels[at + 3] as uint32) << 24);
	}
	return pixels;
}

struct Size {
	width: int32;
	height: int32;
}

function sizeOf(bytes: Readonly<Span<uint8>>, format: ImageFormat): Result<Size, string> {
	if (format == ImageFormat.Png) {
		const info = try pngInfo(bytes, STB_MAX_DIMENSIONS);
		return Result.ok({ width: info.width, height: info.height });
	}
	const info = try jpegInfo(bytes, STB_MAX_DIMENSIONS);
	return Result.ok({ width: info.width, height: info.height });
}

function rgbaOf(bytes: Readonly<Span<uint8>>, format: ImageFormat): Result<uint32[], string> {
	if (format == ImageFormat.Png) {
		const image = try decodePng(bytes, 4, MAX_IMAGE_SIDE);
		return Result.ok(packRgba(image.pixels));
	}
	const image = try decodeJpeg(bytes, 4, MAX_IMAGE_SIDE);
	return Result.ok(packRgba(image.pixels));
}

export function decodeImage(bytes: Readonly<Span<uint8>>): Result<Pixels, ImageError> {
	const format: ImageFormat = try imageFormatOf(bytes);
	if (format == ImageFormat.Ktx2) { return Result.err(ImageError.UnknownFormat); }
	if (format == ImageFormat.Hdr || format == ImageFormat.Exr) { return Result.err(ImageError.FloatPixels); }
	if ((bytes.length as int64) > MAX_ENCODED_LENGTH) { return Result.err(ImageError.TooLarge); }
	if (format == ImageFormat.Webp) {
		const decoded = decodeWebp(bytes);
		if (!decoded.ok) { return Result.err(ImageError.Undecodable); }
		return Result.ok(decoded.value);
	}
	const size = sizeOf(bytes, format);
	if (!size.ok) { return Result.err(ImageError.Undecodable); }
	const { width, height } = size.value;
	if (width <= 0 || height <= 0) { return Result.err(ImageError.Undecodable); }
	if (width > MAX_IMAGE_SIDE || height > MAX_IMAGE_SIDE) {
		return Result.err(ImageError.TooLarge);
	}
	let decoded = rgbaOf(bytes, format);
	if (!decoded.ok || decoded.value.length != width * height) {
		return Result.err(ImageError.Undecodable);
	}
	const image: Pixels = { pixels: move decoded.value, width: width, height: height };
	return Result.ok(turnedUpright(image, orientationOf(bytes, format)));
}

// Disposal method 3 is refused: stb_image reads its "two frames back" canvas from before the
// start of its output buffer. Method 2 restores the canvas as it was before the frame, where
// a browser shows the transparent background.
export function decodeAnimation(
	bytes: Readonly<Span<uint8>>,
): Result<DecodedAnimation, ImageError> {
	if (!isGif(bytes)) { return Result.err(ImageError.NotGif); }
	if ((bytes.length as int64) > MAX_ENCODED_LENGTH) { return Result.err(ImageError.TooLarge); }
	const scan = gifScan(bytes);
	if (!scan.ok) {
		const refused = scan.error == GifScanError.Disposal3;
		return Result.err(refused ? ImageError.UnsupportedDisposal : ImageError.Undecodable);
	}
	const width = scan.value.width;
	const height = scan.value.height;
	const frameCount = scan.value.frameCount;
	if (width > MAX_IMAGE_SIDE || height > MAX_IMAGE_SIDE) {
		return Result.err(ImageError.TooLarge);
	}
	const bytesNeeded: int64 = (width as int64) * (height as int64) * (frameCount as int64) * 4;
	if (bytesNeeded > MAX_ANIMATION_BYTES) { return Result.err(ImageError.TooLarge); }
	const decoded = decodeGif(bytes, MAX_IMAGE_SIDE);
	if (!decoded.ok) { return Result.err(ImageError.Undecodable); }
	let frames = decoded.value;
	if (frames.width != width || frames.height != height || frames.frameCount != frameCount) {
		return Result.err(ImageError.Undecodable);
	}
	let delays: Vec<int32> = move frames.delays;
	for (let i: int32 = 0; i < frameCount; i++) { delays[i] = gifDelayMs(delays[i]); }
	return Result.ok({
		pixels: move frames.pixels, delays: delays, width: width, height: height,
		frameCount: frameCount,
	});
}
