// Void Asset — a GPU texture from a ready image entry, holding the entry while it lives, as a
// three.js Texture keeps its ImageBitmap (WebGPUTextureUtils.js:1012-1032): a lost context copies
// the same image again (gpu/texture.ms realloc), and the last release frees it (imageLoad.ms).

import { Texture, TextureError, create, upload, close } from "../gpu/texture";
import { LoadState } from "../loader/load";
import { ImageEntry, holdImage, releaseImage } from "./imageLoad";

export enum ImageTextureError {
	Pending,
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
	import { copyExternal } from "../gpu/texture";

	export function uploadImage(this texture: Texture, entry: ImageEntry): Result<int32, TextureError> {
		return texture.copyExternal(entry.externalImage);
	}
} else {
	export function uploadImage(this texture: Texture, entry: ImageEntry): Result<int32, TextureError> {
		return texture.upload(entry.pixels);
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

// Holds `entry` once more for the texture; a Pending or Failed entry is refused by name.
export function imageTexture(entry: ImageEntry): Result<ImageTexture, ImageTextureError> {
	const state = entry.loadState();
	if (state == LoadState.Pending) { return Result.err(ImageTextureError.Pending); }
	if (state == LoadState.Failed) { return Result.err(ImageTextureError.Failed); }
	const texture: Texture = Texture.create(entry.width, entry.height, (owner: Texture): void => {
		const again: Result<int32, TextureError> = owner.uploadImage(entry);
		if (!again.ok) { stopOnRefusedRecopy(entry, again.error); }
	});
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
