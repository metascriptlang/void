// Void Asset — the GPU images of an image entry. Every 2D and 3D texture of an entry draws the same
// one, and it stays while the entry is idle, so a picture drawn again is neither decoded nor uploaded
// again (Heaps Image.toTexture, hxd/res/Image.hx:658; Bevy, one GpuImage per asset). The entry keeps
// no pixels once they are uploaded, so a lost device loads its file again. Until the image is there the
// texture is one clear texel, as three.js draws its default texture (Textures.js:475-480), and then
// takes the image and its size by itself.

import {
	Texture, TextureError, TextureSize, create, upload, uploadBlocks, close, currentView, mipLevelCount, resize, sizeOnDevice,
} from "../gpu/texture";
import { PixelFormat } from "../gpu/door";
import { blockFormatOn } from "../gpu/doorGpu.ms";
import { hasDevice, longestTextureSide } from "../gpu/feature";
import { BlockFormat, BlockImage } from "./ktx2";
import { LoadState, whenSettled } from "../loader/load";
import { ImageEntry, dropDrawnWith, holdImage, releaseImage } from "./imageLoad";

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

when (emcc && !voidDummy) {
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

function stopOnRefusedRecopy(entry: ImageEntry, error: TextureError): never {
	console.log(`the texture of ${entry.url} could not take its image again: ${error.toString()}`);
	unreachable;
}

function textureError(error: TextureError): ImageTextureError {
	return match (error) {
		TextureError.ViewRefused => ImageTextureError.ViewRefused,
		TextureError.FormatNotSupported => ImageTextureError.FormatNotSupported,
		_ => ImageTextureError.ImageRefused,
	};
}

const CLEAR_TEXEL: uint32[] = [0];

// Which levels an image has beside the one its file holds: none, or a full chain void3d draws, which
// averages colours and data apart. Blocks bring the levels of their file, whichever is asked for.
export enum ImageLevels { One, Colours, Data }

class DrawnImage {
	levels: ImageLevels;
	texture: Texture;
	clear: boolean = true;

	constructor(levels: ImageLevels, texture: Texture) {
		this.levels = levels;
		this.texture = texture;
	}
}

// Beside the entries, not in them: a texture's realloc captures its entry, so the entry may not reach
// the texture (loader/load.ms says the same of its listeners).
const drawnOf: Map<ImageEntry, DrawnImage[]> = new Map<ImageEntry, DrawnImage[]>();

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
	const levels = entry.blocks !== null ? ImageLevels.One : asked;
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
		entry.whenSettled((): void => {
			if (entry.loadState() == LoadState.Failed) { console.error(`void2d: ${entry.url} did not load (${entry.error}); it stays clear`); }
			if (entry.loadState() == LoadState.Ready) { takeImage(entry); }
		});
	}
	return made;
}

// Uploads the entry's image, or one clear texel while it has none to give.
function fill(entry: ImageEntry, levels: ImageLevels, owner: Texture): Result<int32, TextureError> {
	const ready = entry.loadState() == LoadState.Ready && blocksRefusal(entry) === null;
	if (ready && !entry.hasContents()) { entry.loadAgain((): void => { takeImage(entry); }); }
	const clear = !ready || !entry.hasContents();
	for (const drawn of drawnOf.get(entry) ?? []) { if (drawn.levels == levels) { drawn.clear = clear; } }
	if (clear) {
		owner.width = 1;
		owner.height = 1;
		return owner.upload(CLEAR_TEXEL);
	}
	const size = sizeOf(entry);
	const blocks = entry.blocks;
	owner.width = levels == ImageLevels.One ? entry.width : size.width;
	owner.height = levels == ImageLevels.One ? entry.height : size.height;
	const uploaded = blocks !== null
		? uploadBlockImage(owner, blocks)
		: copyImage(owner, entry, size, levels == ImageLevels.One ? 1 : mipLevelCount(size.width, size.height));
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
	if (texture.currentView() != 0) {
		if (!drawn.clear) { return Result.ok(texture); }
		if (!entry.hasContents()) { return Result.ok(null); }
	}
	texture.resize(entry.width, entry.height);
	const filled = fill(entry, drawn.levels, texture);
	if (!filled.ok) { return Result.err(filled.error); }
	return Result.ok(drawn.clear ? null : texture);
}

// Holds `entry` once more for the texture; a Failed entry is refused by name. The size of a Pending
// one is 1 by 1 until settleLoads sees the image arrive, so cut tiles from it only then. One that
// fails stays clear. Before there is a device the image waits for the first draw, as in three.js
// (WebGLTextures.js:661 @61de141).
export function imageTexture(entry: ImageEntry): Result<ImageTexture, ImageTextureError> {
	const state = entry.loadState();
	if (state == LoadState.Failed) { return Result.err(ImageTextureError.Failed); }
	if (state == LoadState.Ready && hasDevice()) {
		const refused = blocksRefusal(entry);
		if (refused !== null) { return Result.err(refused); }
		const filled = textureOf(entry, ImageLevels.One);
		if (!filled.ok) { return Result.err(textureError(filled.error)); }
	}
	return Result.ok(new ImageTexture(entry.holdImage(), drawnImage(entry, ImageLevels.One).texture));
}

export function release(this image: ImageTexture): void { image.entry.releaseImage(); }
