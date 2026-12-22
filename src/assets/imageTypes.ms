// Void Asset — image formats, errors and pixels, alike on every target.

export enum ImageFormat {
	Png,
	Jpeg,
	Webp,
	Ktx2,
	Hdr,
	Exr,
}

export enum ImageError {
	UnknownFormat,
	Undecodable,
	TooLarge,
	NotGif,
	UnsupportedDisposal,
	FloatPixels,
}

// hxd.Pixels, RGBA8: one 0xAABBGGRR word per pixel, row by row from the top.
export struct Pixels {
	pixels: uint32[];
	width: int32;
	height: int32;
}

// Linear light, brighter than 1 where the file is: red, green, blue and alpha as one half float each
// (hdrHalf.ms), row by row from the top.
export struct FloatPixels {
	halves: uint16[];
	width: int32;
	height: int32;
}

export const FLOAT_TEXEL_BYTES: int32 = 8;

// D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION: no backend here can draw a longer side.
export const MAX_IMAGE_SIDE: int32 = 16384;
// A 16384 by 8192 panorama, the longest a backend draws.
const MAX_FLOAT_BYTES: int64 = 1073741824;

// Why a float picture of this size is not read, or "".
export function floatSizeProblem(width: int64, height: int64): string {
	if (width <= 0 || height <= 0) { return "it has no pixels"; }
	if (width > (MAX_IMAGE_SIDE as int64) || height > (MAX_IMAGE_SIDE as int64)) { return `longer than ${MAX_IMAGE_SIDE} pixels a side`; }
	return width * height * (FLOAT_TEXEL_BYTES as int64) > MAX_FLOAT_BYTES ? `${width}x${height} half-float pixels take more than 1 GB` : "";
}
export const MAX_ENCODED_LENGTH: int64 = 2147483647;

function spells(bytes: Readonly<Span<uint8>>, text: string): boolean {
	if (bytes.length < text.length) { return false; }
	for (let i: int32 = 0; i < text.length; i++) {
		if ((bytes[i] as int32) != text.charCodeAt(i)) { return false; }
	}
	return true;
}

// The two program names Godot takes (modules/hdr/image_loader_hdr.cpp:36 @e7cfa29).
export function isHdr(bytes: Readonly<Span<uint8>>): boolean {
	return spells(bytes, "#?RADIANCE") || spells(bytes, "#?RGBE");
}

export function isExr(bytes: Readonly<Span<uint8>>): boolean {
	return bytes.length >= 4
		&& bytes[0] == 0x76 && bytes[1] == 0x2F && bytes[2] == 0x31 && bytes[3] == 0x01;
}

function isPng(bytes: Readonly<Span<uint8>>): boolean {
	return bytes.length >= 8
		&& bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
		&& bytes[4] == 0x0D && bytes[5] == 0x0A && bytes[6] == 0x1A && bytes[7] == 0x0A;
}

function isJpeg(bytes: Readonly<Span<uint8>>): boolean {
	return bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
}

function isWebp(bytes: Readonly<Span<uint8>>): boolean {
	return bytes.length >= 12
		&& bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
		&& bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50;
}

const KTX2_IDENTIFIER: readonly uint8[] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A];

export function isKtx2(bytes: Readonly<Span<uint8>>): boolean {
	if (bytes.length < KTX2_IDENTIFIER.length) { return false; }
	for (let i = 0; i < (KTX2_IDENTIFIER.length as int32); i++) {
		if (bytes[i] != KTX2_IDENTIFIER[i]) { return false; }
	}
	return true;
}

// By the first bytes, as hxd.res.Image.getInfo does, with the signatures glTF 2.0 lists
// for image/png and image/jpeg, the RIFF form type for WebP, KTX2's identifier, and the first words
// of a Radiance and of an OpenEXR file.
export function imageFormatOf(bytes: Readonly<Span<uint8>>): Result<ImageFormat, ImageError> {
	if (isPng(bytes)) { return Result.ok(ImageFormat.Png); }
	if (isJpeg(bytes)) { return Result.ok(ImageFormat.Jpeg); }
	if (isWebp(bytes)) { return Result.ok(ImageFormat.Webp); }
	if (isKtx2(bytes)) { return Result.ok(ImageFormat.Ktx2); }
	if (isHdr(bytes)) { return Result.ok(ImageFormat.Hdr); }
	if (isExr(bytes)) { return Result.ok(ImageFormat.Exr); }
	return Result.err(ImageError.UnknownFormat);
}

// Every frame is the whole canvas, composed by stb_image, one frame after another in `pixels`.
// `delays` are milliseconds.
export struct DecodedAnimation {
	pixels: uint32[];
	delays: Vec<int32>;
	width: int32;
	height: int32;
	frameCount: int32;
}

export const MAX_ANIMATION_BYTES: int64 = 268435456;
const BROWSER_MIN_DELAY_MS: int32 = 10;
const BROWSER_DEFAULT_DELAY_MS: int32 = 100;

export function isGif(bytes: Readonly<Span<uint8>>): boolean {
	return bytes.length >= 6
		&& bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38
		&& (bytes[4] == 0x37 || bytes[4] == 0x39) && bytes[5] == 0x61;
}

export function gifDelayMs(milliseconds: int32): int32 {
	return milliseconds <= BROWSER_MIN_DELAY_MS ? BROWSER_DEFAULT_DELAY_MS : milliseconds;
}
