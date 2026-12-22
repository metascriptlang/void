// Void Asset — a GPU texture from an image entry, holding the entry while it lives, as a three.js
// Texture keeps its ImageBitmap (WebGPUTextureUtils.js:1012-1032): a lost context copies the same
// image again (gpu/texture.ms realloc), and the last release frees it (imageLoad.ms). Until the
// image arrives the texture is one clear texel, as three.js draws its default texture
// (Textures.js:475-480), and then takes the image and its size by itself.

import {
	Texture, TextureError, TextureSize, create, upload, uploadBlocks, close, isClosed, mipLevelCount, resize, sizeOnDevice,
} from "../gpu/texture";
import { PixelFormat } from "../gpu/door";
import { blockFormatOn } from "../gpu/doorGpu.ms";
import { longestTextureSide } from "../gpu/feature";
import { BlockFormat, BlockImage } from "./ktx2";
import { LoadState, whenSettled } from "../loader/load";
import { ImageEntry, holdImage, releaseImage } from "./imageLoad";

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

// Blocks bring the mips their file holds.
export function uploadImage(this texture: Texture, entry: ImageEntry): Result<int32, TextureError> {
	const blocks = entry.blocks;
	if (blocks !== null) { return uploadBlockImage(texture, blocks); }
	return copyImage(texture, entry, sizeOf(entry), 1);
}

export function uploadImageBase(this texture: Texture, entry: ImageEntry): Result<int32, TextureError> {
	const size = sizeOf(entry);
	return copyImage(texture, entry, size, mipLevelCount(size.width, size.height));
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

// The arrived image in place of the clear texel; blocks this device has no use for leave it clear.
function takeImage(texture: Texture, entry: ImageEntry): void {
	const refused = blocksRefusal(entry);
	if (refused === null) { texture.resize(entry.width, entry.height); return; }
	console.error(`void2d: ${entry.url} cannot be drawn on this device (${refused.toString()}); it stays clear`);
	texture.resize(1, 1);
}

// Holds `entry` once more for the texture; a Failed entry is refused by name. The size of a Pending
// one is 1 by 1 until settleLoads sees the image arrive, so cut tiles from it only then. One that
// fails stays clear.
export function imageTexture(entry: ImageEntry): Result<ImageTexture, ImageTextureError> {
	const state = entry.loadState();
	if (state == LoadState.Failed) { return Result.err(ImageTextureError.Failed); }
	const pending = state == LoadState.Pending;
	const texture: Texture = Texture.create(pending ? 1 : entry.width, pending ? 1 : entry.height, (owner: Texture): void => {
		const ready = entry.loadState() == LoadState.Ready && owner.width == entry.width && owner.height == entry.height &&
			blocksRefusal(entry) === null;
		if (!ready) { owner.width = 1; owner.height = 1; }
		const again: Result<int32, TextureError> = ready ? owner.uploadImage(entry) : owner.upload(CLEAR_TEXEL);
		if (!again.ok) { stopOnRefusedRecopy(entry, again.error); }
	});
	when (hcr || voidLiveAssets) {
		entry.whenReloaded((): void => {
			if (!texture.isClosed()) { takeImage(texture, entry); }
		});
	}
	if (pending) {
		entry.whenSettled((): void => {
			if (entry.loadState() == LoadState.Failed) { console.error(`void2d: ${entry.url} did not load (${entry.error}); it stays clear`); }
			if (entry.loadState() == LoadState.Ready && !texture.isClosed()) { takeImage(texture, entry); }
		});
		return Result.ok(new ImageTexture(entry.holdImage(), texture));
	}
	const refused = blocksRefusal(entry);
	if (refused !== null) {
		texture.close();
		return Result.err(refused);
	}
	const uploaded: Result<int32, TextureError> = texture.uploadImage(entry);
	if (!uploaded.ok) {
		texture.close();
		return Result.err(textureError(uploaded.error));
	}
	return Result.ok(new ImageTexture(entry.holdImage(), texture));
}

export function release(this image: ImageTexture): void {
	image.texture.close();
	image.entry.releaseImage();
}
