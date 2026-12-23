// Void Asset — KTX2 files that hold blocks a GPU samples as they are, every mip in the file (Bevy
// bevy_image/src/ktx2.rs:32-262 @451aa55b1). A level is stored plain or with ZLIB; those of Basis
// Universal and those packed with Zstandard are read after useBasis() (basis.ms).

import { MAX_IMAGE_SIDE, isKtx2 } from "./imageTypes";

when (emcc) {
	// The page inflated the levels already (imageLoad.c), so what is still packed is broken.
	function inflated(file: Readonly<Span<uint8>>, from: int32, stored: int32, expected: int32): uint8[] | null { return null; }
} else {
	import { zlibDecode } from "./inflate";

	function inflated(file: Readonly<Span<uint8>>, from: int32, stored: int32, expected: int32): uint8[] | null {
		const out = zlibDecode(file.slice(from, from + stored), stored, expected, true);
		return out.ok && out.value.length == expected ? out.value.bytes : null;
	}
}

// Rgba8 is no block: a Basis Universal picture for a device without its families, or one whose sides
// are not whole blocks.
export enum BlockFormat { Bc1, Bc3, Bc4, Bc5, Bc7, Etc2Rgb8, Etc2Rgba8, EacR11, EacRg11, Astc4x4, Rgba8 }

export enum Ktx2Error {
	NotKtx2,
	BasisUniversal,
	Zstandard,
	BadBasis,
	UnknownFormat,
	UnknownSupercompression,
	NotFlat,
	BadSize,
	BadLevel,
}

// `blocks` holds the levels one after another, the whole image first; each is its size rounded up
// to whole blocks, and for Rgba8 its texels.
export struct BlockImage {
	format: BlockFormat;
	width: int32;
	height: int32;
	levels: int32;
	blocks: uint8[];
}

export struct Ktx2Header {
	width: int32;
	height: int32;
	levels: int32;
	scheme: int32;
}

// Where a level's bytes lie in the file, and their length once unpacked.
export struct Ktx2Level {
	from: int32;
	stored: int32;
	whole: int32;
}

// The families of blocks a device samples, among those Basis Universal becomes.
export struct BasisTargets {
	bc7: boolean;
	astc4x4: boolean;
	etc2: boolean;
}

export type ZstdDecoder = Sendable<(packed: uint8[], expected: int32) => uint8[] | null>;

export type Etc1sDecoder = Sendable<(
	file: Readonly<Span<uint8>>, header: Readonly<Ktx2Header>, hasAlpha: boolean, targets: Readonly<BasisTargets>,
) => Result<BlockImage, Ktx2Error>>;

// `blocks` is the 16-byte blocks of every level, which the decoder may write over.
export type UastcDecoder = Sendable<(
	blocks: uint8[], header: Readonly<Ktx2Header>, targets: Readonly<BasisTargets>,
) => Result<BlockImage, Ktx2Error>>;

// What useBasis turns on, handed to a decode that may run on the pool.
export struct Ktx2Codecs {
	zstd: ZstdDecoder;
	etc1s: Etc1sDecoder;
	uastc: UastcDecoder;
	targets: BasisTargets;
}

let turnedOn: (() => Ktx2Codecs) | null = null;
let codec: string | null = null;

// `named` says how a page's Worker that reads glTF learns of it, as gltfPackedView.ms does of its codec.
export function decodeKtx2With(make: (() => Ktx2Codecs) | null, named: string | null): void {
	turnedOn = make;
	codec = named;
}

export function ktx2Codec(): string | null { return codec; }

// Asked on the frame, once per file: which blocks the device samples is known only there.
export function ktx2Codecs(): Ktx2Codecs | null {
	const make = turnedOn;
	return make === null ? null : make();
}

export const LEVEL_INDEX: int32 = 80;
const LEVEL_ENTRY: int32 = 24;
const PLAIN: int32 = 0;
const BASIS_LZ: int32 = 1;
const ZSTANDARD: int32 = 2;
const ZLIB: int32 = 3;
const BLOCK_SIDE: int32 = 4;
const OUT_OF_RANGE: int32 = -1;

// Khronos Data Format colour models, and the length of a descriptor of one sample and of two.
const MODEL_ETC1S: int32 = 163;
const MODEL_UASTC: int32 = 166;
const ONE_SAMPLE: int32 = 44;
const TWO_SAMPLES: int32 = 60;

export function word(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	const value = (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8)
		| ((bytes[at + 2] as uint32) << 16) | ((bytes[at + 3] as uint32) << 24);
	return value > 2147483647 ? OUT_OF_RANGE : value as int32;
}

export function longWord(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	return word(bytes, at + 4) == 0 ? word(bytes, at) : OUT_OF_RANGE;
}

// VkFormat, 0 being none, which only Basis Universal has. An sRGB format is read as its unorm twin,
// because Void's shaders decode the colour themselves, as they do for an RGBA8 image.
function blockFormat(vkFormat: int32): Result<BlockFormat, Ktx2Error> {
	return match (vkFormat) {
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
		BlockFormat.Rgba8 => 4,
		_ => 16,
	};
}

export function mipSide(side: int32, level: int32): int32 { return Math.max(1, side >> level); }

export function blocksAcross(side: int32): int32 { return (side + BLOCK_SIDE - 1) / BLOCK_SIDE; }

export function levelBytes(format: BlockFormat, width: int32, height: int32, level: int32): int32 {
	const across = mipSide(width, level);
	const down = mipSide(height, level);
	return (format == BlockFormat.Rgba8 ? across * down : blocksAcross(across) * blocksAcross(down)) * blockBytes(format);
}

export function chainBytes(format: BlockFormat, header: Readonly<Ktx2Header>): int32 {
	let total: int32 = 0;
	for (let level: int32 = 0; level < header.levels; level++) { total += levelBytes(format, header.width, header.height, level); }
	return total;
}

// A GPU takes blocks only for a whole number of them (Dawn Texture.cpp:430-441 @da6952f30).
export function isWholeBlocks(width: int32, height: int32): boolean {
	return width % BLOCK_SIDE == 0 && height % BLOCK_SIDE == 0;
}

function fullChain(width: int32, height: int32): int32 {
	let levels = 1;
	while (mipSide(Math.max(width, height), levels - 1) > 1) { levels++; }
	return levels;
}

function headerOf(file: Readonly<Span<uint8>>, inBlocks: boolean): Result<Ktx2Header, Ktx2Error> {
	const width = word(file, 20);
	const height = word(file, 24);
	const depth = word(file, 28);
	const layers = word(file, 32);
	const faces = word(file, 36);
	if (depth != 0 || layers < 0 || layers > 1 || faces != 1) { return Result.err(Ktx2Error.NotFlat); }
	if (width <= 0 || height <= 0 || width > MAX_IMAGE_SIDE || height > MAX_IMAGE_SIDE ||
		(inBlocks && !isWholeBlocks(width, height))) {
		return Result.err(Ktx2Error.BadSize);
	}
	// 0 asks the reader to make the mips, which blocks do not allow.
	const levels = Math.max(1, word(file, 40));
	if (word(file, 40) < 0 || levels > fullChain(width, height) ||
		LEVEL_INDEX + levels * LEVEL_ENTRY > (file.length as int32)) {
		return Result.err(Ktx2Error.BadLevel);
	}
	return Result.ok({ width: width, height: height, levels: levels, scheme: word(file, 44) });
}

// Null when the level is not all in the file.
export function levelOf(file: Readonly<Span<uint8>>, level: int32): Ktx2Level | null {
	const entry = LEVEL_INDEX + level * LEVEL_ENTRY;
	const from = longWord(file, entry);
	const stored = longWord(file, entry + 8);
	if (from < 0 || stored < 0 || (from as int64) + (stored as int64) > (file.length as int64)) { return null; }
	return { from: from, stored: stored, whole: longWord(file, entry + 16) };
}

// The blocks of every level, one after another, each level as long as its size asks.
function unpackedLevels(
	file: Readonly<Span<uint8>>, header: Readonly<Ktx2Header>, format: BlockFormat,
	codecs: Readonly<Ktx2Codecs> | null,
): Result<uint8[], Ktx2Error> {
	const scheme = header.scheme;
	if (scheme != PLAIN && scheme != ZLIB && scheme != ZSTANDARD) { return Result.err(Ktx2Error.UnknownSupercompression); }
	if (scheme == ZSTANDARD && codecs === null) { return Result.err(Ktx2Error.Zstandard); }
	for (let level: int32 = 0; level < header.levels; level++) {
		const held = levelOf(file, level);
		const expected = levelBytes(format, header.width, header.height, level);
		if (held === null || held.whole != expected || (scheme == PLAIN && held.stored != expected)) {
			return Result.err(Ktx2Error.BadLevel);
		}
	}
	const blocks: uint8[] = new Array<uint8>(chainBytes(format, header));
	let at: int32 = 0;
	for (let level: int32 = 0; level < header.levels; level++) {
		const held = levelOf(file, level);
		if (held === null) { return Result.err(Ktx2Error.BadLevel); }
		if (scheme == PLAIN) {
			for (let i: int32 = 0; i < held.whole; i++) { blocks[at + i] = file[held.from + i]; }
		} else {
			const bytes = scheme == ZLIB || codecs === null
				? inflated(file, held.from, held.stored, held.whole)
				: codecs.zstd(file.slice(held.from, held.from + held.stored), held.whole);
			if (bytes === null) { return Result.err(Ktx2Error.BadLevel); }
			for (let i: int32 = 0; i < held.whole; i++) { blocks[at + i] = bytes[i]; }
		}
		at += held.whole;
	}
	return Result.ok(blocks);
}

// Which of the two kinds of Basis Universal the file holds is in its data format descriptor; ETC1S has
// alpha when that names two samples (KTX 2.0 §3.10.2).
function readBasis(
	file: Readonly<Span<uint8>>, header: Readonly<Ktx2Header>, codecs: Readonly<Ktx2Codecs>,
): Result<BlockImage, Ktx2Error> {
	const from = word(file, 48);
	const length = word(file, 52);
	if (from < LEVEL_INDEX || length < ONE_SAMPLE || (from as int64) + (length as int64) > (file.length as int64)) {
		return Result.err(Ktx2Error.BadBasis);
	}
	const model = file[from + 12] as int32;
	if (model == MODEL_ETC1S) {
		if (header.scheme != BASIS_LZ) { return Result.err(Ktx2Error.UnknownSupercompression); }
		return codecs.etc1s(file, header, length >= TWO_SAMPLES, codecs.targets);
	}
	if (model != MODEL_UASTC) { return Result.err(Ktx2Error.UnknownFormat); }
	const blocks = try unpackedLevels(file, header, BlockFormat.Astc4x4, codecs);
	return codecs.uastc(blocks, header, codecs.targets);
}

// Without `codecs`, which is ktx2Codecs(), what needs useBasis is refused.
export function readKtx2(
	file: Readonly<Span<uint8>>, codecs: Readonly<Ktx2Codecs> | null = null,
): Result<BlockImage, Ktx2Error> {
	if (!isKtx2(file) || file.length < LEVEL_INDEX) { return Result.err(Ktx2Error.NotKtx2); }
	const vkFormat = word(file, 12);
	const header = try headerOf(file, vkFormat != 0);
	if (vkFormat == 0) {
		return codecs === null ? Result.err(Ktx2Error.BasisUniversal) : readBasis(file, header, codecs);
	}
	const format = try blockFormat(vkFormat);
	const blocks = try unpackedLevels(file, header, format, codecs);
	return Result.ok({ format: format, width: header.width, height: header.height, levels: header.levels, blocks: blocks });
}

export function describe(this error: Ktx2Error): string {
	return match (error) {
		Ktx2Error.NotKtx2 => "not a KTX2 file",
		Ktx2Error.BasisUniversal => "a Basis Universal texture; call useBasis() from src/assets/basis before loading one",
		Ktx2Error.Zstandard => "its levels are packed with Zstandard; call useBasis() from src/assets/basis before loading one",
		Ktx2Error.BadBasis => "its Basis Universal data is cut short or broken",
		Ktx2Error.UnknownFormat => "its texel format is none of BC1, BC3, BC4, BC5, BC7, ETC2, EAC, ASTC 4x4, ETC1S and UASTC LDR",
		Ktx2Error.UnknownSupercompression => "its levels are packed with something other than BasisLZ, Zstandard and ZLIB",
		Ktx2Error.NotFlat => "it holds a volume, an array or a cube map, not one image",
		Ktx2Error.BadSize => "its sides are not multiples of 4 within the longest a GPU takes",
		Ktx2Error.BadLevel => "a mip level is cut short or of the wrong size",
	};
}
