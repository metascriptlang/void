// One solid 4x4 block per compressed format, and what a draw of it reads back: the bytes are
// written by hand from each format's specification, so no encoder is trusted with its own output.

import {
	LoadAction, PixelFormat, commit, endPass, makeLevelView, makeTargetImage, makeTextureView,
} from "../gpu/door";
import { blockFormatOn, doorReadTextureTexels } from "../gpu/doorGpu.ms";
import { ColorAttachment, NO_DEPTH, beginPass, layoutOf } from "../gpu/target";
import { FilterMode, Wrap } from "../gpu/state";
import { Texture, TextureError, create, uploadBlocks } from "../gpu/texture";
import { ScaledCopy, drawScaledCopy, empty, makeScreenTriangle } from "../void3d/screenFx";
import { linearClampSampler, DrawContext } from "../void3d/draw";
import { ImageId } from "../gpu/handles";

export struct SolidBlock {
	format: PixelFormat;
	block: uint8[];
	red: int32;
	green: int32;
	blue: int32;
}

const EAC_FULL: uint8[] = [0xFF, 0, 0, 0, 0, 0, 0, 0];
const BC4_FULL: uint8[] = [0xFF, 0xFF, 0, 0, 0, 0, 0, 0];
const ZERO: uint8[] = [0, 0, 0, 0, 0, 0, 0, 0];
const BC1_RED: uint8[] = [0x00, 0xF8, 0x00, 0xF8, 0, 0, 0, 0];
const BC1_GREEN: uint8[] = [0xE0, 0x07, 0xE0, 0x07, 0, 0, 0, 0];
const BC1_BLUE: uint8[] = [0x1F, 0x00, 0x1F, 0x00, 0, 0, 0, 0];
const ETC2_RED: uint8[] = [0xFF, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00];

export const SOLID_BLOCKS: SolidBlock[] = [
	{ format: PixelFormat.Bc1, block: BC1_RED, red: 255, green: 0, blue: 0 },
	{ format: PixelFormat.Bc3, block: BC4_FULL.concat(BC1_BLUE), red: 0, green: 0, blue: 255 },
	{ format: PixelFormat.Bc4, block: BC4_FULL, red: 255, green: 0, blue: 0 },
	{ format: PixelFormat.Bc5, block: ZERO.concat(BC4_FULL), red: 0, green: 255, blue: 0 },
	{
		format: PixelFormat.Bc7,
		block: [0x20, 0xFF, 0x3F, 0, 0, 0, 0xFC, 0xFF, 0x03, 0, 0, 0, 0, 0, 0, 0],
		red: 255, green: 0, blue: 0,
	},
	{ format: PixelFormat.Etc2Rgb8, block: ETC2_RED, red: 255, green: 0, blue: 0 },
	{ format: PixelFormat.Etc2Rgba8, block: EAC_FULL.concat(ETC2_RED), red: 255, green: 0, blue: 0 },
	{ format: PixelFormat.EacR11, block: EAC_FULL, red: 255, green: 0, blue: 0 },
	{ format: PixelFormat.EacRg11, block: ZERO.concat(EAC_FULL), red: 0, green: 255, blue: 0 },
	{
		format: PixelFormat.Astc4x4,
		block: [0xFC, 0xFD, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0, 0, 0xFF, 0xFF],
		red: 255, green: 0, blue: 0,
	},
];

// An 8x4 image of one solid block, or the TextureError that refused it.
export function solidTexture(solid: SolidBlock): Result<Texture, TextureError> {
	const texture: Texture = Texture.create(8, 4, null);
	const _uploaded: int32 = try texture.uploadBlocks(repeated(solid.block, 2), 1, solid.format);
	return Result.ok(texture);
}

export const CHAIN_COLOURS: int32[][] = [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 0, 0]];

// Levels of 8x8, 4x4, 2x2 and 1x1 texels in CHAIN_COLOURS; `levels` of them.
export function chainTexture(levels: int32): Result<Texture, TextureError> {
	const chain: uint8[] = repeated(BC1_RED, 4).concat(BC1_GREEN).concat(BC1_BLUE).concat(BC1_RED);
	const texture: Texture = Texture.create(8, 8, null);
	const bytes: int32 = (levels + 3) * 8;
	const _uploaded: int32 = try texture.uploadBlocks(chain.slice(0, bytes), levels, PixelFormat.Bc1);
	return Result.ok(texture);
}

const SIDE: int32 = 8;

// The first texel of an 8x8 draw of `level` of `texture`, alone in its view.
function drawnLevel(context: DrawContext, texture: Texture, level: int32): uint8[] {
	const image: ImageId = makeTargetImage(SIDE, SIDE, PixelFormat.Rgba8);
	const targets: ColorAttachment[] = [{
		view: makeTextureView(image), format: PixelFormat.Rgba8, load: LoadAction.Clear,
		clear: { x: 0.0, y: 0.0, z: 0.0, w: 0.0 }, generation: texture.generation,
	}];
	const copy: ScaledCopy = ScaledCopy.empty();
	beginPass(targets, NO_DEPTH);
	drawScaledCopy(copy, makeLevelView(texture.image, level), context.linearClampSampler(),
		makeScreenTriangle(), SIDE, SIDE, false, layoutOf(targets, NO_DEPTH));
	endPass();
	commit();
	let texels: Vec<uint8> = new Array(SIDE * SIDE * 4);
	if (doorReadTextureTexels(image, 0, 0, SIDE, SIDE, texels) != 1) { return []; }
	const last: int32 = (SIDE * SIDE - 1) * 4;
	return [texels[0], texels[1], texels[2], texels[last], texels[last + 1], texels[last + 2]];
}

function differs(name: string, read: uint8[], red: int32, green: int32, blue: int32): string {
	const wanted: int32[] = [red, green, blue, red, green, blue];
	for (let i = 0; i < 6; i++) {
		if (read.length != 6 || Math.abs((read[i] as int32) - wanted[i]) > 3) {
			return `${name}: read ${read.join(",")}, wanted ${wanted.join(",")}`;
		}
	}
	return "";
}

function repeated(block: uint8[], count: int32): uint8[] {
	let out: uint8[] = [];
	for (let i = 0; i < count; i++) { out = out.concat(block); }
	return out;
}

// What went wrong for each compressed format this device has; `tested` counts them.
export function solidBlockFailures(context: DrawContext, ref tested: int32): string[] {
	const failures: string[] = [];
	for (const solid of SOLID_BLOCKS) {
		const name = solid.format.toString();
		const made = solidTexture(solid);
		if (!blockFormatOn(solid.format)) {
			if (made.ok || made.error != TextureError.FormatNotSupported) {
				failures.push(`${name}: uploaded on a device without it`);
			}
			continue;
		}
		tested += 1;
		if (!made.ok) { failures.push(`${name}: ${made.error.toString()}`); continue; }
		const wrong = differs(name, drawnLevel(context, made.value, 0), solid.red, solid.green, solid.blue);
		if (wrong != "") { failures.push(wrong); }
	}
	return failures;
}

export function blockChainFailures(context: DrawContext, levels: int32): string[] {
	const made = chainTexture(levels);
	if (!made.ok) { return [`${levels} levels: ${made.error.toString()}`]; }
	const failures: string[] = [];
	for (let level = 0; level < levels; level++) {
		const c = CHAIN_COLOURS[level];
		const wrong = differs(`level ${level} of ${levels}`, drawnLevel(context, made.value, level), c[0], c[1], c[2]);
		if (wrong != "") { failures.push(wrong); }
	}
	return failures;
}
