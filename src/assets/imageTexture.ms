// Void Asset — a GPU texture from an image entry, holding the entry while it lives, as a three.js
// Texture keeps its ImageBitmap (WebGPUTextureUtils.js:1012-1032): a lost context copies the same
// image again (gpu/texture.ms realloc), and the last release frees it (imageLoad.ms). Until the
// image arrives the texture is one clear texel, as three.js draws its default texture
// (Textures.js:475-480), and then takes the image and its size by itself.

import { Texture, TextureError, create, upload, uploadBase, close, isClosed, resize } from "../gpu/texture";
import { LoadState, whenSettled } from "../loader/load";
import { ImageEntry, holdImage, releaseImage } from "./imageLoad";

when (hcr || voidLiveAssets) { import { whenReloaded } from "../loader/live"; }

export enum ImageTextureError {
	Failed,
	ImageRefused,
	ViewRefused,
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
	import { copyExternal, mipLevelCount } from "../gpu/texture";

	export function uploadImage(this texture: Texture, entry: ImageEntry): Result<int32, TextureError> {
		return texture.copyExternal(entry.externalImage);
	}

	export function uploadImageBase(this texture: Texture, entry: ImageEntry): Result<int32, TextureError> {
		return texture.copyExternal(entry.externalImage, mipLevelCount(texture.width, texture.height));
	}
} else {
	export function uploadImage(this texture: Texture, entry: ImageEntry): Result<int32, TextureError> {
		return texture.upload(entry.pixels);
	}

	export function uploadImageBase(this texture: Texture, entry: ImageEntry): Result<int32, TextureError> {
		return texture.uploadBase(entry.pixels);
	}
}

function stopOnRefusedRecopy(entry: ImageEntry, error: TextureError): never {
	console.log(`the texture of ${entry.url} could not take its image again: ${error.toString()}`);
	unreachable;
}

function textureError(error: TextureError): ImageTextureError {
	return match (error) {
		TextureError.ViewRefused => ImageTextureError.ViewRefused,
		_ => ImageTextureError.ImageRefused,
	};
}

const CLEAR_TEXEL: uint32[] = [0];

// Holds `entry` once more for the texture; a Failed entry is refused by name. The size of a Pending
// one is 1 by 1 until settleLoads sees the image arrive, so cut tiles from it only then. One that
// fails stays clear.
export function imageTexture(entry: ImageEntry): Result<ImageTexture, ImageTextureError> {
	const state = entry.loadState();
	if (state == LoadState.Failed) { return Result.err(ImageTextureError.Failed); }
	const pending = state == LoadState.Pending;
	const texture: Texture = Texture.create(pending ? 1 : entry.width, pending ? 1 : entry.height, (owner: Texture): void => {
		const ready = entry.loadState() == LoadState.Ready && owner.width == entry.width && owner.height == entry.height;
		const again: Result<int32, TextureError> = ready ? owner.uploadImage(entry) : owner.upload(CLEAR_TEXEL);
		if (!again.ok) { stopOnRefusedRecopy(entry, again.error); }
	});
	when (hcr || voidLiveAssets) {
		entry.whenReloaded((): void => {
			if (!texture.isClosed()) { texture.resize(entry.width, entry.height); }
		});
	}
	if (pending) {
		entry.whenSettled((): void => {
			if (entry.loadState() == LoadState.Failed) { console.error(`void2d: ${entry.url} did not load (${entry.error}); it stays clear`); }
			if (entry.loadState() == LoadState.Ready && !texture.isClosed()) { texture.resize(entry.width, entry.height); }
		});
		return Result.ok(new ImageTexture(entry.holdImage(), texture));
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
