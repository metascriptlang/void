// Void Asset — KTX2 files that hold blocks a GPU samples as they are, every mip in the file (Bevy
// bevy_image/src/ktx2.rs:32-262 @451aa55b1). A level is stored plain or with ZLIB. Basis Universal
// is refused by name: its blocks need a transcoder first.

import { MAX_IMAGE_SIDE, isKtx2 } from "./imageTypes";

when (emcc) {
	// The page inflated the levels already (imageLoad.c), so what is still packed is broken.
	function inflated(file: Readonly<Span<uint8>>, from: int32, stored: int32, expected: int32): uint8[] | null { return null; }
} else {
	import { zlibDecode } from "./png";

	function inflated(file: Readonly<Span<uint8>>, from: int32, stored: int32, expected: int32): uint8[] | null {
		const out = zlibDecode(file.slice(from, from + stored), stored, expected, true);
		return out.ok && out.value.length == expected ? out.value.bytes : null;
	}
}

export enum BlockFormat { Bc1, Bc3, Bc4, Bc5, Bc7, Etc2Rgb8, Etc2Rgba8, EacR11, EacRg11, Astc4x4 }

export enum Ktx2Error {
	NotKtx2,
	BasisUniversal,
	UnknownFormat,
	UnknownSupercompression,
	NotFlat,
	BadSize,
	BadLevel,
}

// `blocks` holds the levels one after another, the whole image first; each is its size rounded up
// to whole blocks.
export struct BlockImage {
	format: BlockFormat;
	width: int32;
	height: int32;
	levels: int32;
	blocks: uint8[];
}

const LEVEL_INDEX: int32 = 80;
const LEVEL_ENTRY: int32 = 24;
const PLAIN: int32 = 0;
const ZLIB: int32 = 3;
const BLOCK_SIDE: int32 = 4;
const OUT_OF_RANGE: int32 = -1;

function word(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	const value = (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8)
		| ((bytes[at + 2] as uint32) << 16) | ((bytes[at + 3] as uint32) << 24);
	return value > 2147483647 ? OUT_OF_RANGE : value as int32;
}

function longWord(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	return word(bytes, at + 4) == 0 ? word(bytes, at) : OUT_OF_RANGE;
}

// VkFormat. An sRGB format is read as its unorm twin, because Void's shaders decode the colour
// themselves, as they do for an RGBA8 image.
function blockFormat(vkFormat: int32): Result<BlockFormat, Ktx2Error> {
	return match (vkFormat) {
		0 => Result.err(Ktx2Error.BasisUniversal),
		131 | 132 | 133 | 134 => Result.ok(BlockFormat.Bc1),
		137 | 138 => Result.ok(BlockFormat.Bc3),
		139 => Result.ok(BlockFormat.Bc4),
		141 => Result.ok(BlockFormat.Bc5),
		145 | 146 => Result.ok(BlockFormat.Bc7),
		147 | 148 => Result.ok(BlockFormat.Etc2Rgb8),
		151 | 152 => Result.ok(BlockFormat.Etc2Rgba8),
		153 => Result.ok(BlockFormat.EacR11),
		155 => Result.ok(BlockFormat.EacRg11),
		157 | 158 => Result.ok(BlockFormat.Astc4x4),
		_ => Result.err(Ktx2Error.UnknownFormat),
	};
}

function blockBytes(format: BlockFormat): int32 {
	return match (format) {
		BlockFormat.Bc1 | BlockFormat.Bc4 | BlockFormat.Etc2Rgb8 | BlockFormat.EacR11 => 8,
		_ => 16,
	};
}

function mipSide(side: int32, level: int32): int32 { return Math.max(1, side >> level); }

export function levelBytes(format: BlockFormat, width: int32, height: int32, level: int32): int32 {
	const across = (mipSide(width, level) + BLOCK_SIDE - 1) / BLOCK_SIDE;
	const down = (mipSide(height, level) + BLOCK_SIDE - 1) / BLOCK_SIDE;
	return across * down * blockBytes(format);
}

function fullChain(width: int32, height: int32): int32 {
	let levels = 1;
	while (mipSide(Math.max(width, height), levels - 1) > 1) { levels++; }
	return levels;
}

export function readKtx2(file: Readonly<Span<uint8>>): Result<BlockImage, Ktx2Error> {
	if (!isKtx2(file) || file.length < LEVEL_INDEX) { return Result.err(Ktx2Error.NotKtx2); }
	const format = try blockFormat(word(file, 12));
	const width = word(file, 20);
	const height = word(file, 24);
	const depth = word(file, 28);
	const layers = word(file, 32);
	const faces = word(file, 36);
	if (depth != 0 || layers < 0 || layers > 1 || faces != 1) { return Result.err(Ktx2Error.NotFlat); }
	// A GPU takes blocks only for a whole number of them (Dawn Texture.cpp:430-441 @da6952f30).
	if (width <= 0 || height <= 0 || width > MAX_IMAGE_SIDE || height > MAX_IMAGE_SIDE ||
		width % BLOCK_SIDE != 0 || height % BLOCK_SIDE != 0) {
		return Result.err(Ktx2Error.BadSize);
	}
	const scheme = word(file, 44);
	if (scheme != PLAIN && scheme != ZLIB) { return Result.err(Ktx2Error.UnknownSupercompression); }
	// 0 asks the reader to make the mips, which blocks do not allow.
	const levels = Math.max(1, word(file, 40));
	if (word(file, 40) < 0 || levels > fullChain(width, height) ||
		LEVEL_INDEX + levels * LEVEL_ENTRY > (file.length as int32)) {
		return Result.err(Ktx2Error.BadLevel);
	}
	let total: int32 = 0;
	for (let level = 0; level < levels; level++) { total += levelBytes(format, width, height, level); }
	const blocks: uint8[] = new Array<uint8>(total);
	let at: int32 = 0;
	for (let level = 0; level < levels; level++) {
		const entry = LEVEL_INDEX + level * LEVEL_ENTRY;
		const from = longWord(file, entry);
		const stored = longWord(file, entry + 8);
		const expected = levelBytes(format, width, height, level);
		if (from < 0 || stored < 0 || (from as int64) + (stored as int64) > (file.length as int64) ||
			longWord(file, entry + 16) != expected || (scheme == PLAIN && stored != expected)) {
			return Result.err(Ktx2Error.BadLevel);
		}
		if (scheme == PLAIN) {
			for (let i = 0; i < expected; i++) { blocks[at + i] = file[from + i]; }
		} else {
			const bytes = inflated(file, from, stored, expected);
			if (bytes === null) { return Result.err(Ktx2Error.BadLevel); }
			for (let i = 0; i < expected; i++) { blocks[at + i] = bytes[i]; }
		}
		at += expected;
	}
	return Result.ok({ format: format, width: width, height: height, levels: levels, blocks: blocks });
}

export function describe(this error: Ktx2Error): string {
	return match (error) {
		Ktx2Error.NotKtx2 => "not a KTX2 file",
		Ktx2Error.BasisUniversal =>
			"a Basis Universal texture; convert it to GPU blocks first (ktx transcode --target bc7 --zlib)",
		Ktx2Error.UnknownFormat => "its texel format is none of BC1, BC3, BC4, BC5, BC7, ETC2, EAC and ASTC 4x4",
		Ktx2Error.UnknownSupercompression => "its levels are packed with something other than ZLIB",
		Ktx2Error.NotFlat => "it holds a volume, an array or a cube map, not one image",
		Ktx2Error.BadSize => "its sides are not multiples of 4 within the longest a GPU takes",
		Ktx2Error.BadLevel => "a mip level is cut short or of the wrong size",
	};
}
