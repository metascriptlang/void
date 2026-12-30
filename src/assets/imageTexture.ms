// Void Asset — the GPU images of an image entry. Every 2D and 3D texture of an entry draws the same
// one, and it stays while the entry is idle, so a picture drawn again is neither decoded nor uploaded
// again (Heaps Image.toTexture, hxd/res/Image.hx:658; Bevy, one GpuImage per asset). The entry keeps
// no pixels once they are uploaded, so a lost device loads its file again. Until the image is there the
// texture is one clear texel, as three.js draws its default texture (Textures.js:475-480), and then
// takes the image and its size by itself. A picture of floats is drawn as a colour like any other, or
// kept in linear light for an environment (panoramaTexture).

import {
	Texture, TextureError, TextureSize, create, upload, uploadBlocks, uploadHalves, close, currentView, mipLevelCount, resize,
	sizeOnDevice,
} from "../gpu/texture";
import { PixelFormat } from "../gpu/door";
import { blockFormatOn } from "../gpu/doorGpu.ms";
import { hasDevice, longestTextureSide } from "../gpu/feature";
import { BlockFormat, BlockImage, chainBytes, isWholeBlocks } from "./ktx2";
import { FloatPixels } from "./imageTypes";
import { encodedHalves } from "./hdrHalf";
import { shrunkHalves } from "./shrink";
import { LoadState, whenSettledWithoutFrame } from "../loader/load";
import { ImageEntry, dropDrawnWith, holdImage, releaseImage } from "./imageLoad";
import { NO_VIEW } from "../gpu/handles";

when (hcr || voidLiveAssets) { import { whenReloaded } from "../loader/live"; }

export enum ImageTextureError {
	Failed,
	ImageRefused,
	ViewRefused,
	FormatNotSupported,
	TooLarge,
}

export class ImageTexture {
	entry: ImageEntry;
	texture: Texture;

	constructor(entry: ImageEntry, texture: Texture) {
		this.entry = entry;
		this.texture = texture;
	}
}

when (emcc && !voidDummy && !voidCpu) {
	import { copyExternal } from "../gpu/texture";
	import { voidImageDrop, voidImageShrunk } from "./imageLoad.h";

	function copyImage(texture: Texture, entry: ImageEntry, size: TextureSize, levels: int32): Result<int32, TextureError> {
		if (size.width == entry.width && size.height == entry.height) {
			return texture.copyExternal(entry.externalImage, size, levels);
		}
		const smaller = voidImageShrunk(entry.externalImage, size.width, size.height);
		defer voidImageDrop(smaller);
		return texture.copyExternal(smaller, size, levels);
	}
} else {
	import { uploadSized } from "../gpu/texture";
	import { shrunk } from "./shrink";

	function copyImage(texture: Texture, entry: ImageEntry, size: TextureSize, levels: int32): Result<int32, TextureError> {
		if (size.width == entry.width && size.height == entry.height) {
			return texture.uploadSized(entry.pixels, size, levels);
		}
		return texture.uploadSized(shrunk(entry.pixels, entry.width, entry.height, size.width, size.height), size, levels);
	}
}

// The size `entry` takes on this device, told when it is not its own.
function sizeOf(entry: ImageEntry): TextureSize {
	const size = sizeOnDevice(entry.width, entry.height);
	if (size.width != entry.width || size.height != entry.height) {
		console.error(`void: ${entry.url} is ${entry.width}x${entry.height}, longer than a texture of this device; ` +
			`it is drawn from ${size.width}x${size.height}`);
	}
	return size;
}

function pixelFormat(format: BlockFormat): PixelFormat {
	return match (format) {
		BlockFormat.Bc1 => PixelFormat.Bc1,
		BlockFormat.Bc3 => PixelFormat.Bc3,
		BlockFormat.Bc4 => PixelFormat.Bc4,
		BlockFormat.Bc5 => PixelFormat.Bc5,
		BlockFormat.Bc7 => PixelFormat.Bc7,
		BlockFormat.Etc2Rgb8 => PixelFormat.Etc2Rgb8,
		BlockFormat.Etc2Rgba8 => PixelFormat.Etc2Rgba8,
		BlockFormat.EacR11 => PixelFormat.EacR11,
		BlockFormat.EacRg11 => PixelFormat.EacRg11,
		BlockFormat.Astc4x4 => PixelFormat.Astc4x4,
		BlockFormat.Rgba8 => PixelFormat.Rgba8,
	};
}

// Why this device cannot draw the blocks of `entry`, which nothing here converts or makes smaller.
function blocksRefusal(entry: ImageEntry): ImageTextureError | null {
	const blocks = entry.blocks;
	if (blocks === null) { return null; }
	if (!blockFormatOn(pixelFormat(blocks.format))) { return ImageTextureError.FormatNotSupported; }
	return Math.max(blocks.width, blocks.height) > longestTextureSide() ? ImageTextureError.TooLarge : null;
}

function uploadBlockImage(texture: Texture, blocks: BlockImage): Result<int32, TextureError> {
	return texture.uploadBlocks(blocks.blocks, blocks.levels, pixelFormat(blocks.format));
}

// A colour is encoded as an 8-bit image's is; data and a panorama keep the file's own values.
function uploadFloats(
	texture: Texture, floats: FloatPixels, size: TextureSize, levels: ImageLevels, count: int32,
): Result<int32, TextureError> {
	const halves = size.width == floats.width && size.height == floats.height
		? floats.halves
		: shrunkHalves(floats.halves, floats.width, floats.height, size.width, size.height);
	const linear = levels == ImageLevels.Linear || levels == ImageLevels.Data;
	return texture.uploadHalves(linear ? halves : encodedHalves(halves), size, count, linear);
}

function stopOnRefusedRecopy(entry: ImageEntry, error: TextureError): never {
	console.log(`the texture of ${entry.url} could not take its image again: ${error.toString()}`);
	unreachable;
}

function textureError(error: TextureError): ImageTextureError {
	return match (error) {
		TextureError.ViewRefused => ImageTextureError.ViewRefused,
		TextureError.FormatNotSupported => ImageTextureError.FormatNotSupported,
		TextureError.BadSize | TextureError.ImageRefused => ImageTextureError.ImageRefused,
	};
}

const CLEAR_TEXEL: uint32[] = [0];

// Which levels an image has beside the one its file holds: none, or a full chain void3d draws, which
// averages colours and data apart. Blocks bring the levels of their file, whichever is asked for.
// Linear is one level of the values a picture of floats has, which One encodes as a colour; an image
// of 8 bits is the same in both.
export enum ImageLevels { One, Colours, Data, Linear }

export class DrawnImage {
	levels: ImageLevels;
	texture: Texture;
	clear: boolean = true;
	// The small levels of a block image large enough to go without the others, and whether it does
	// (textureBudget.ms).
	tail: BlockImage | null = null;
	coarse: boolean = false;

	constructor(levels: ImageLevels, texture: Texture) {
		this.levels = levels;
		this.texture = texture;
	}
}

// Beside the entries, not in them: a texture's realloc captures its entry, so the entry may not reach
// the texture (loader/load.ms says the same of its listeners).
export const drawnOf: Map<ImageEntry, DrawnImage[]> = new Map<ImageEntry, DrawnImage[]>();

dropDrawnWith((entry: ImageEntry): void => {
	const known = drawnOf.get(entry);
	if (known === null) { return; }
	drawnOf.delete(entry);
	for (const drawn of known) { drawn.texture.close(); }
});

// Each texture of `entry` still clear gives up its texel for the image the entry holds now.
function takeImage(entry: ImageEntry): void {
	const known = drawnOf.get(entry);
	if (known === null) { return; }
	const refused = blocksRefusal(entry);
	if (refused !== null) {
		console.error(`void2d: ${entry.url} cannot be drawn on this device (${refused.toString()}); it stays clear`);
	}
	if (entry.state != LoadState.Ready) { return; }
	for (const drawn of known) {
		if (drawn.clear) { drawn.texture.resize(entry.width, entry.height); }
	}
}

function drawnImage(entry: ImageEntry, asked: ImageLevels): DrawnImage {
	const encoded = asked == ImageLevels.Linear && entry.state == LoadState.Ready && entry.floats === null;
	const levels = entry.blocks !== null || encoded ? ImageLevels.One : asked;
	const known = drawnOf.get(entry);
	if (known !== null) {
		for (const drawn of known) { if (drawn.levels == levels) { return drawn; } }
	}
	const ready = entry.state == LoadState.Ready;
	const texture: Texture = Texture.create(ready ? entry.width : 1, ready ? entry.height : 1, (owner: Texture): void => {
		const filled = fill(entry, levels, owner);
		if (!filled.ok) { stopOnRefusedRecopy(entry, filled.error); }
	});
	const made = new DrawnImage(levels, texture);
	if (known !== null) { known.push(made); return made; }
	drawnOf.set(entry, [made]);
	when (hcr || voidLiveAssets) {
		entry.whenReloaded((): void => {
			for (const drawn of drawnOf.get(entry) ?? []) { drawn.clear = true; }
			takeImage(entry);
		});
	}
	if (entry.state == LoadState.Pending) {
		entry.whenSettledWithoutFrame((): void => {
			if (entry.loadState() == LoadState.Failed) { console.error(`void2d: ${entry.url} did not load (${entry.error}); it stays clear`); }
			if (entry.loadState() == LoadState.Ready) { takeImage(entry); }
		});
	}
	return made;
}

// The levels no longer than this stay in memory, so a texture can go down to them at once.
const TAIL_SIDE: int32 = 64;

function tailOf(image: BlockImage): BlockImage | null {
	const { format, width, height, levels } = image;
	let from: int32 = 0;
	while (from < levels - 1 && Math.max(width >> from, height >> from) > TAIL_SIDE) { from++; }
	while (from > 0 && !isWholeBlocks(width >> from, height >> from)) { from--; }
	if (from == 0) { return null; }
	const finer: int32 = chainBytes(format, { width, height, levels: from, scheme: 0 });
	return {
		format, width: width >> from, height: height >> from, levels: levels - from,
		blocks: image.blocks.slice(finer),
	};
}

// `drawn` with the small levels of its image alone, at its full size to whoever measures it.
export function dropToTail(drawn: DrawnImage): void {
	const tail = drawn.tail;
	if (tail === null) { return; }
	const texture = drawn.texture;
	texture.resize(texture.width, texture.height);
	drawn.coarse = texture.uploadBlocks(tail.blocks, tail.levels, pixelFormat(tail.format),
		{ width: tail.width, height: tail.height }).ok;
}

// Every level again, from the contents `entry` has just loaded once more.
export function fillAgain(entry: ImageEntry, drawn: DrawnImage): void {
	drawn.texture.resize(entry.width, entry.height);
	const filled = fill(entry, drawn.levels, drawn.texture);
	if (!filled.ok) { stopOnRefusedRecopy(entry, filled.error); }
}

// Uploads the entry's image, or one clear texel while it has none to give.
function fill(entry: ImageEntry, levels: ImageLevels, owner: Texture): Result<int32, TextureError> {
	const ready = entry.loadState() == LoadState.Ready && blocksRefusal(entry) === null;
	if (ready && !entry.hasContents()) { entry.loadAgain((): void => { takeImage(entry); }); }
	const clear = !ready || !entry.hasContents();
	for (const drawn of drawnOf.get(entry) ?? []) {
		if (drawn.levels != levels) { continue; }
		drawn.clear = clear;
		drawn.coarse = false;
		drawn.tail = !clear && entry.blocks !== null ? tailOf(entry.blocks) : null;
	}
	if (clear) {
		owner.width = 1;
		owner.height = 1;
		return owner.upload(CLEAR_TEXEL);
	}
	const size = sizeOf(entry);
	const blocks = entry.blocks;
	const floats = entry.floats;
	const count = levels == ImageLevels.Colours || levels == ImageLevels.Data ? mipLevelCount(size.width, size.height) : 1;
	owner.width = levels == ImageLevels.One ? entry.width : size.width;
	owner.height = levels == ImageLevels.One ? entry.height : size.height;
	const uploaded = blocks !== null ? uploadBlockImage(owner, blocks)
		: floats !== null ? uploadFloats(owner, floats, size, levels, count)
		: copyImage(owner, entry, size, count);
	if (uploaded.ok) { entry.letGoOfPixels(); }
	return uploaded;
}

// The texture of a Ready entry with its image in it, or null while the file loads again for pixels an
// earlier upload took.
export function textureOf(entry: ImageEntry, levels: ImageLevels): Result<Texture | null, TextureError> {
	const refused = blocksRefusal(entry);
	if (refused !== null) {
		return Result.err(refused == ImageTextureError.TooLarge ? TextureError.BadSize : TextureError.FormatNotSupported);
	}
	const drawn = drawnImage(entry, levels);
	const texture = drawn.texture;
	if (texture.currentView() != NO_VIEW) {
		if (!drawn.clear) { return Result.ok(texture); }
		if (!entry.hasContents()) { return Result.ok(null); }
	}
	texture.resize(entry.width, entry.height);
	try fill(entry, drawn.levels, texture);
	return Result.ok(drawn.clear ? null : texture);
}

// Holds `entry` once more for the texture; a Failed entry is refused by name. The size of a Pending
// one is 1 by 1 until the image arrives, so cut tiles from it only then. One that
// fails stays clear. Before there is a device the image waits for the first draw, as in three.js
// (WebGLTextures.js:661 @61de141).
export function imageTexture(entry: ImageEntry): Result<ImageTexture, ImageTextureError> {
	return textureWith(entry, ImageLevels.One);
}

// The texture of a panorama that lights a scene, for Environment.fromPanorama: a Radiance or OpenEXR
// picture in linear light, an 8-bit one as it is. Ask for it once `entry.loaded` has resolved, since an
// environment takes its size.
export function panoramaTexture(entry: ImageEntry): Result<ImageTexture, ImageTextureError> {
	return textureWith(entry, ImageLevels.Linear);
}

function textureWith(entry: ImageEntry, levels: ImageLevels): Result<ImageTexture, ImageTextureError> {
	const state = entry.loadState();
	if (state == LoadState.Failed) { return Result.err(ImageTextureError.Failed); }
	if (state == LoadState.Ready && hasDevice()) {
		const refused = blocksRefusal(entry);
		if (refused !== null) { return Result.err(refused); }
		const filled = textureOf(entry, levels);
		if (!filled.ok) { return Result.err(textureError(filled.error)); }
	}
	return Result.ok(new ImageTexture(entry.holdImage(), drawnImage(entry, levels).texture));
}

export function release(this image: ImageTexture): void { image.entry.releaseImage(); }
