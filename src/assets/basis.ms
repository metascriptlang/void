// Void Asset — Basis Universal pictures in KTX2, as glTF's KHR_texture_basisu holds them, and levels
// packed with Zstandard, for an app that opens such files:
//
//     useBasis();                         // once, before the first load
//
// A picture comes out in the blocks the device samples, those three.js picks (KTX2Loader.js:745-900
// @61de141): BC7, else ASTC 4x4 for UASTC and ETC2 for ETC1S, BC7 being first for the reason
// textureVariant.ms gives. It comes out as RGBA8 texels where the device samples none of them, where its
// sides are not whole blocks, and while there is no device yet.

import {
	BasisTargets, BlockFormat, BlockImage, Ktx2Codecs, Ktx2Error, Ktx2Header, LEVEL_INDEX, blocksAcross, chainBytes,
	decodeKtx2With, isWholeBlocks, levelBytes, levelOf, mipSide,
} from "./ktx2";
import { lengthAt, longLengthAt, uint16At } from "./littleEndian";
import { zeros8 } from "./stbCommon";
import { BLOCK_BYTES, BlockBits, putTexels } from "./basisBits";
import { Bc7Block } from "./basisBc7";
import { Etc1sCodebooks, readEtc1sTables } from "./basisEtc1s";
import { UastcBlock } from "./basisUastc";
import { zstdDecode } from "./zstd";

// A Worker is told which blocks to make, and links no GPU.
when (!voidWorker) {
	import { hasDevice } from "../gpu/feature";
	import { PixelFormat } from "../gpu/door";
	import { blockFormatOn } from "../gpu/doorGpu.ms";
	when (emcc) { import { decodeBesideFrame } from "./pictureWorkers"; }

	export function useBasis(): void {
		decodeKtx2With((): Ktx2Codecs => basisCodecs(targetsOfDevice()), "gltfWorker.ms -d:voidGltfBasis");
		when (raiser) {} else {
			when (emcc) { decodeBesideFrame("pictureWorker.ms -d:voidPictureBasis"); }
		}
	}

	function targetsOfDevice(): BasisTargets {
		if (!hasDevice()) { return { bc7: false, astc4x4: false, etc2: false }; }
		return {
			bc7: blockFormatOn(PixelFormat.Bc7),
			astc4x4: blockFormatOn(PixelFormat.Astc4x4),
			etc2: blockFormatOn(PixelFormat.Etc2Rgba8),
		};
	}
}

export function basisCodecs(targets: BasisTargets): Ktx2Codecs {
	return { zstd: zstdDecode, etc1s: etc1sImage, uastc: uastcImage, targets: targets };
}

function imageOf(format: BlockFormat, header: Readonly<Ktx2Header>, blocks: uint8[]): Result<BlockImage, Ktx2Error> {
	return Result.ok({ format: format, width: header.width, height: header.height, levels: header.levels, blocks: blocks });
}

function uastcFormat(header: Readonly<Ktx2Header>, targets: Readonly<BasisTargets>): BlockFormat {
	if (!isWholeBlocks(header.width, header.height)) { return BlockFormat.Rgba8; }
	if (targets.bc7) { return BlockFormat.Bc7; }
	return targets.astc4x4 ? BlockFormat.Astc4x4 : BlockFormat.Rgba8;
}

function uastcImage(blocks: uint8[], header: Readonly<Ktx2Header>, targets: Readonly<BasisTargets>): Result<BlockImage, Ktx2Error> {
	const format = uastcFormat(header, targets);
	const block = new UastcBlock();
	if (format != BlockFormat.Rgba8) {
		const packed = new Bc7Block();
		for (let at: int32 = 0; at < (blocks.length as int32); at += BLOCK_BYTES) {
			if (!block.read(blocks, at)) { return Result.err(Ktx2Error.BadBasis); }
			if (format == BlockFormat.Bc7) { packed.from(block, blocks, at); } else { block.astc(blocks, at); }
		}
		return imageOf(format, header, blocks);
	}
	const picture: uint8[] = new Array<uint8>(chainBytes(format, header));
	const texels = zeros8(64);
	let at: int32 = 0;
	let start: int32 = 0;
	for (let level: int32 = 0; level < header.levels; level++) {
		const width = mipSide(header.width, level);
		const height = mipSide(header.height, level);
		for (let y: int32 = 0; y < blocksAcross(height); y++) {
			for (let x: int32 = 0; x < blocksAcross(width); x++) {
				if (!block.read(blocks, at)) { return Result.err(Ktx2Error.BadBasis); }
				block.texels(texels);
				putTexels(texels, picture, start, width, height, x, y);
				at += BLOCK_BYTES;
			}
		}
		start += levelBytes(format, header.width, header.height, level);
	}
	return imageOf(format, header, picture);
}

function etc1sFormat(header: Readonly<Ktx2Header>, hasAlpha: boolean, targets: Readonly<BasisTargets>): BlockFormat {
	if (!isWholeBlocks(header.width, header.height)) { return BlockFormat.Rgba8; }
	if (targets.bc7) { return BlockFormat.Bc7; }
	if (!targets.etc2) { return BlockFormat.Rgba8; }
	return hasAlpha ? BlockFormat.Etc2Rgba8 : BlockFormat.Etc2Rgb8;
}

// ktxBasisLzGlobalHeader, then 20 bytes a level: its flags, and where its colour slice and its alpha
// slice lie in the level (KTX 2.0 §BasisLZ Global Data).
const GLOBAL_HEADER: int32 = 20;
const LEVEL_SLICES: int32 = 20;
const NEEDS_LAST_FRAME: uint8 = 2;

struct Etc1sFile {
	books: Etc1sCodebooks;
	slices: int32;
}

function openEtc1s(file: Readonly<Span<uint8>>, header: Readonly<Ktx2Header>): Etc1sFile | null {
	const from = longLengthAt(file, 64);
	const length = longLengthAt(file, 72);
	if (from < LEVEL_INDEX || length < GLOBAL_HEADER ||
		(from as int64) + (length as int64) > (file.length as int64)) {
		return null;
	}
	const endpoints = uint16At(file, from);
	const selectors = uint16At(file, from + 2);
	const endpointBytes = lengthAt(file, from + 4);
	const selectorBytes = lengthAt(file, from + 8);
	const tableBytes = lengthAt(file, from + 12);
	if (endpoints == 0 || selectors == 0 || endpointBytes <= 0 || selectorBytes <= 0 || tableBytes <= 0) { return null; }
	const books: int32 = GLOBAL_HEADER + LEVEL_SLICES * header.levels;
	if ((books as int64) + (endpointBytes as int64) + (selectorBytes as int64) + (tableBytes as int64) > (length as int64)) { return null; }
	const endpointsAt = from + books;
	const selectorsAt = endpointsAt + endpointBytes;
	const tablesAt = selectorsAt + selectorBytes;
	const tables = readEtc1sTables(file.slice(tablesAt, tablesAt + tableBytes));
	if (tables === null || !tables.readEndpoints(file.slice(endpointsAt, selectorsAt), endpoints) ||
		!tables.readSelectors(file.slice(selectorsAt, tablesAt), selectors)) {
		return null;
	}
	return { books: tables, slices: from + GLOBAL_HEADER };
}

// The slice named by the two words at `named`, or null when it is not in its level or is broken.
function sliceOf(
	file: Readonly<Span<uint8>>, books: Etc1sCodebooks, named: int32, level: int32, width: int32, height: int32,
): uint32[] | null {
	const held = levelOf(file, level);
	const at = lengthAt(file, named);
	const length = lengthAt(file, named + 4);
	if (held === null || at < 0 || length <= 0 || (at as int64) + (length as int64) > (held.stored as int64)) { return null; }
	const from = held.from + at;
	return books.slice(file.slice(from, from + length), blocksAcross(width), blocksAcross(height));
}

function etc1sImage(
	file: Readonly<Span<uint8>>, header: Readonly<Ktx2Header>, hasAlpha: boolean, targets: Readonly<BasisTargets>,
): Result<BlockImage, Ktx2Error> {
	const opened = openEtc1s(file, header);
	if (opened === null) { return Result.err(Ktx2Error.BadBasis); }
	const books = opened.books;
	const format = etc1sFormat(header, hasAlpha, targets);
	const out: uint8[] = new Array<uint8>(chainBytes(format, header));
	const texels = zeros8(64);
	const bits = new BlockBits();
	let at: int32 = 0;
	let start: int32 = 0;
	for (let level: int32 = 0; level < header.levels; level++) {
		const width = mipSide(header.width, level);
		const height = mipSide(header.height, level);
		const named = opened.slices + level * LEVEL_SLICES;
		if ((file[named] & NEEDS_LAST_FRAME) != 0) { return Result.err(Ktx2Error.NotFlat); }
		const colours = sliceOf(file, books, named + 4, level, width, height);
		const alphas = hasAlpha ? sliceOf(file, books, named + 12, level, width, height) : null;
		if (colours === null || (hasAlpha && alphas === null)) { return Result.err(Ktx2Error.BadBasis); }
		const across = blocksAcross(width);
		for (let i: int32 = 0; i < (colours.length as int32); i++) {
			const colour = colours[i];
			const alpha: uint32 | null = alphas === null ? null : alphas[i];
			match (format) {
				BlockFormat.Bc7 => { books.bc7(colour, alpha, bits, out, at); at += BLOCK_BYTES; },
				BlockFormat.Rgba8 => {
					books.texels(colour, alpha, texels);
					putTexels(texels, out, start, width, height, i % across, i / across);
				},
				_ => {
					if (alpha !== null) { books.eacAlpha(alpha, out, at); at += BLOCK_BYTES / 2; }
					books.etc1(colour, out, at);
					at += BLOCK_BYTES / 2;
				},
			};
		}
		start += levelBytes(format, header.width, header.height, level);
	}
	return imageOf(format, header, out);
}
