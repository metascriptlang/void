// Void Asset — the way up a camera wrote into a picture: Exif's Orientation tag, read from a JPEG or
// a PNG as Chrome's createImageBitmap applies it. Chrome ignores the one in a WebP, so this does too.

import { ImageFormat, Pixels } from "./imageTypes";

const ORIENTATION_TAG: int32 = 0x0112;
const TYPE_SHORT: int32 = 3;
const UPRIGHT: int32 = 1;
const IFD_ENTRY_BYTES: int64 = 12;

function word(bytes: Readonly<Span<uint8>>, at: int64, littleEndian: boolean): int32 {
	const first = bytes[at as int32] as int32;
	const second = bytes[(at + 1) as int32] as int32;
	return littleEndian ? first | (second << 8) : (first << 8) | second;
}

function long(bytes: Readonly<Span<uint8>>, at: int64, littleEndian: boolean): int64 {
	const first = word(bytes, at, littleEndian) as int64;
	const second = word(bytes, at + 2, littleEndian) as int64;
	return littleEndian ? first + second * 65536 : first * 65536 + second;
}

function spells(bytes: Readonly<Span<uint8>>, at: int64, text: string): boolean {
	if (at + (text.length as int64) > (bytes.length as int64)) { return false; }
	for (let i: int32 = 0; i < (text.length as int32); i++) {
		if ((bytes[(at as int32) + i] as int32) != (text.charCodeAt(i) as int32)) { return false; }
	}
	return true;
}

// The tag in the first directory of the TIFF block at `start`, up to `end`.
function tiffOrientation(bytes: Readonly<Span<uint8>>, start: int64, end: int64): int32 {
	if (start + 8 > end) { return UPRIGHT; }
	const littleEndian = spells(bytes, start, "II");
	if (!littleEndian && !spells(bytes, start, "MM")) { return UPRIGHT; }
	if (word(bytes, start + 2, littleEndian) != 42) { return UPRIGHT; }
	const directory = start + long(bytes, start + 4, littleEndian);
	if (directory + 2 > end) { return UPRIGHT; }
	const count = word(bytes, directory, littleEndian);
	for (let i: int32 = 0; i < count; i++) {
		const entry = directory + 2 + (i as int64) * IFD_ENTRY_BYTES;
		if (entry + IFD_ENTRY_BYTES > end) { return UPRIGHT; }
		if (word(bytes, entry, littleEndian) != ORIENTATION_TAG) { continue; }
		if (word(bytes, entry + 2, littleEndian) != TYPE_SHORT) { return UPRIGHT; }
		const value = word(bytes, entry + 8, littleEndian);
		return value >= 1 && value <= 8 ? value : UPRIGHT;
	}
	return UPRIGHT;
}

function jpegOrientation(bytes: Readonly<Span<uint8>>): int32 {
	const length = bytes.length as int64;
	let at: int64 = 2;
	while (at + 4 <= length && bytes[at as int32] == 0xFF) {
		const marker = bytes[(at + 1) as int32] as int32;
		if (marker == 0xFF) { at++; continue; }
		if (marker == 0xDA || marker == 0xD9) { return UPRIGHT; }
		const end = at + 2 + (word(bytes, at + 2, false) as int64);
		if (end > length || end < at + 4) { return UPRIGHT; }
		if (marker == 0xE1 && end >= at + 10 && spells(bytes, at + 4, "Exif") &&
			bytes[(at + 8) as int32] == 0 && bytes[(at + 9) as int32] == 0) {
			return tiffOrientation(bytes, at + 10, end);
		}
		at = end;
	}
	return UPRIGHT;
}

function pngOrientation(bytes: Readonly<Span<uint8>>): int32 {
	const length = bytes.length as int64;
	let at: int64 = 8;
	while (at + 12 <= length) {
		const end = at + 8 + long(bytes, at, false);
		if (end > length) { return UPRIGHT; }
		if (spells(bytes, at + 4, "eXIf")) { return tiffOrientation(bytes, at + 8, end); }
		at = end + 4;
	}
	return UPRIGHT;
}

export function orientationOf(bytes: Readonly<Span<uint8>>, format: ImageFormat): int32 {
	return match (format) {
		ImageFormat.Jpeg => jpegOrientation(bytes),
		ImageFormat.Png => pngOrientation(bytes),
		ImageFormat.Webp | ImageFormat.Ktx2 | ImageFormat.Hdr | ImageFormat.Exr => UPRIGHT,
	};
}

// `image` as its camera saw it; 5 to 8 lie on a side, so width and height change places.
export function turnedUpright(image: Pixels, orientation: int32): Pixels {
	if (orientation == UPRIGHT) { return image; }
	const onSide = orientation >= 5;
	const width = onSide ? image.height : image.width;
	const height = onSide ? image.width : image.height;
	const fromRight = orientation == 2 || orientation == 3 || orientation == 7 || orientation == 8;
	const fromBottom = orientation == 3 || orientation == 4 || orientation == 6 || orientation == 7;
	const pixels: uint32[] = new Array(image.pixels.length);
	for (let y: int32 = 0; y < height; y++) {
		for (let x: int32 = 0; x < width; x++) {
			const along = onSide ? y : x;
			const down = onSide ? x : y;
			const column = fromRight ? image.width - 1 - along : along;
			const row = fromBottom ? image.height - 1 - down : down;
			pixels[y * width + x] = image.pixels[row * image.width + column];
		}
	}
	return { pixels: pixels, width: width, height: height };
}
