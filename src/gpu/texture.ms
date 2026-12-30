// Sampled textures, through the GPU door: the non-target half of h3d.mat.Texture. A texture
// survives a lost context the way Heaps' does: `realloc` is called when the texture is next
// used (h3d/mat/Texture.hx:166-168), and one without it is lost for good (`isDisposed`, :232-235).

import {
	PixelFormat,
	formatRenderable,
	makeBlockImage,
	makeHalfImage,
	makeImage,
	makeImageMips,
	makeTextureView,
	destroyImage,
	destroyView,
	imageAlive,
	viewAlive,
	contextGeneration,
	frameIndex,
} from "./door";
import { blockFormatOn } from "./doorGpu/deviceFormats";
import { blockImageBytes, fullMipChain, mipSide } from "./doorGpu/textureBytes";
import { longestTextureSide } from "./feature";
import { stop } from "./stop";
import { ImageId, ImageViewId, NO_IMAGE, NO_VIEW } from "./handles";

export enum TextureError {
	BadSize,
	ImageRefused,
	ViewRefused,
	FormatNotSupported,
}

// `pixels` are RGBA8, one 0xAABBGGRR word each, row by row from the top (void3d's TextureData).
export interface Texture {
	width: int32;
	height: int32;
	// Of the image it holds, an adopted one being taken for Rgba8, and whether its colour is linear
	// light, where an 8-bit image's is sRGB-encoded.
	format: PixelFormat;
	linear: boolean;
	image: ImageId;
	view: ImageViewId;
	generation: int32;
	owned: boolean;
	closed: boolean;
	realloc: Owned<(texture: Texture) => void> | null;
	// Its image has room for levels the caller has still to draw (void3d/mipGeneration.ms).
	levelsUndrawn: boolean;
	// The last frame a 3D draw read it, UNSEEN before one, or KEPT_WHOLE (assets/textureBudget.ms).
	seen: int32;
}

export const UNSEEN: int32 = -1;
export const KEPT_WHOLE: int32 = 0x7FFFFFFF;

// h3d.mat.Texture.markVisible, for a reader that asks for the view every frame it draws.
export function markSeen(this texture: Texture): void {
	const frame = frameIndex() as int32;
	if (texture.seen < frame) { texture.seen = frame; }
}

export function create(
	this typeof Texture,
	width: int32,
	height: int32,
	realloc: Owned<(texture: Texture) => void> | null,
): Texture {
	return {
		width: width,
		height: height,
		format: PixelFormat.Rgba8,
		linear: false,
		image: NO_IMAGE,
		view: NO_VIEW,
		generation: 0,
		owned: true,
		closed: false,
		realloc: realloc,
		levelsUndrawn: false,
		seen: UNSEEN,
	};
}

// Levels of the full chain down to 1x1, as h3d Texture.mipLevels counts them (Texture.hx:80-90).
export function mipLevelCount(width: int32, height: int32): int32 {
	return fullMipChain(Math.max(width, height));
}

// Pixels of a chain of `levels` (1 or the full chain, as the door takes it), -1 for any other.
export function mipChainWords(width: int32, height: int32, levels: int32): int64 {
	if (width <= 0 || height <= 0 || levels < 1) { return -1; }
	if (levels != 1 && levels != mipLevelCount(width, height)) { return -1; }
	let words: int64 = 0;
	for (let level = 0; level < levels; level++) {
		words += (mipSide(width, level) as int64) * (mipSide(height, level) as int64);
	}
	return words;
}

export struct TextureSize {
	width: int32;
	height: int32;
}

// The size a picture of `width` by `height` takes on this device: its own, or its shape within the
// longest side a texture can have (three.js resizeImage, WebGLTextures.js:49-91 @61de141).
export function sizeOnDevice(width: int32, height: int32): TextureSize {
	const longest = Math.max(width, height);
	const limit = longestTextureSide();
	if (longest <= limit) { return { width: width, height: height }; }
	return {
		width: Math.max(1, ((width as int64) * (limit as int64) / (longest as int64)) as int32),
		height: Math.max(1, ((height as int64) * (limit as int64) / (longest as int64)) as int32),
	};
}

function reuploadKept(pixels: Vec<uint32>): Owned<(texture: Texture) => void> {
	return (texture: Texture): void => {
		const uploaded: Result<int32, TextureError> = texture.upload(pixels);
		if (!uploaded.ok) { stopOnRefusedRealloc(texture, uploaded.error); }
	};
}

export function fromPixels(
	this typeof Texture,
	pixels: Readonly<Span<uint32>>,
	width: int32,
	height: int32,
	keep: boolean,
): Result<Texture, TextureError> {
	const texture: Texture = Texture.create(width, height, null);
	try texture.upload(pixels);
	if (keep) {
		let kept: Vec<uint32> = new Array(pixels.length);
		for (let i = 0; i < (pixels.length as int32); i++) { kept[i] = pixels[i]; }
		texture.realloc = reuploadKept(kept);
	}
	return Result.ok(texture);
}

export function adopt(
	this typeof Texture,
	image: ImageId,
	view: ImageViewId,
	width: int32,
	height: int32,
): Texture {
	return {
		width: width,
		height: height,
		format: PixelFormat.Rgba8,
		linear: false,
		image: image,
		view: view,
		generation: contextGeneration(),
		owned: false,
		closed: false,
		realloc: null,
		levelsUndrawn: false,
		seen: UNSEEN,
	};
}

function stopOnClosed(call: string): never {
	stop(`${call} on a texture that was closed`);
}

function stopOnRefusedRealloc(texture: Texture, error: TextureError): never {
	stop(`a ${texture.width}x${texture.height} texture's realloc could not ` +
		`upload its pixels again: ${error.toString()}`);
}

function holdsCurrent(this texture: Texture): boolean {
	return texture.view != NO_VIEW && texture.generation == contextGeneration();
}

function forgetHandles(texture: Texture): void {
	texture.format = PixelFormat.Rgba8;
	texture.linear = false;
	texture.image = NO_IMAGE;
	texture.view = NO_VIEW;
	texture.generation = 0;
}

function releaseCurrent(texture: Texture): void {
	if (texture.holdsCurrent() && texture.owned) {
		destroyView(texture.view);
		destroyImage(texture.image);
	}
	forgetHandles(texture);
}

let replacedImages: int32 = 0;

// Moves when a texture gave up an image it may have been drawn with, so whoever kept a recorded
// view records again, as after a lost context.
export function textureRevision(): int32 { return replacedImages; }

// The texture without its image and at another size, filled by `realloc` when it is next drawn
// (h3d/mat/Texture.hx resize).
export function resize(this texture: Texture, width: int32, height: int32): void {
	if (texture.closed) { stopOnClosed("resize"); }
	if (!texture.owned) { stop("resize on an adopted texture; its image is the caller's"); }
	if (texture.holdsCurrent()) { replacedImages++; }
	releaseCurrent(texture);
	texture.width = width;
	texture.height = height;
}

export function isClosed(this texture: Texture): boolean { return texture.closed; }

export function isLost(this texture: Texture): boolean {
	return texture.generation != 0 && texture.generation != contextGeneration();
}

function requireVacant(texture: Texture, call: string): void {
	if (texture.closed) { stopOnClosed(call); }
	if (!texture.owned) { stop(`${call} on an adopted texture; its image is the caller's`); }
	if (texture.holdsCurrent()) {
		stop(`${call} on a texture that holds a live image; its image is ` +
			"immutable, so make a new Texture for new pixels");
	}
	forgetHandles(texture);
}

export function upload(
	this texture: Texture,
	pixels: Readonly<Span<uint32>>,
): Result<int32, TextureError> {
	return texture.uploadMips(pixels, 1);
}

// Level 0 of an image of the full chain, whose other levels the caller draws (makeLevelView).
export function uploadBase(
	this texture: Texture,
	pixels: Readonly<Span<uint32>>,
): Result<int32, TextureError> {
	if ((pixels.length as int64) != mipChainWords(texture.width, texture.height, 1)) {
		return Result.err(TextureError.BadSize);
	}
	requireVacant(texture, "upload");
	const levels: int32 = mipLevelCount(texture.width, texture.height);
	return texture.baseMade(makeImage(pixels, texture.width, texture.height, levels), levels);
}

// `pixels` holds the `levels` of the chain back to back, level 0 first.
export function uploadMips(
	this texture: Texture,
	pixels: Readonly<Span<uint32>>,
	levels: int32,
): Result<int32, TextureError> {
	if ((pixels.length as int64) != mipChainWords(texture.width, texture.height, levels)) {
		return Result.err(TextureError.BadSize);
	}
	requireVacant(texture, "upload");
	const image: ImageId = levels == 1
		? makeImage(pixels, texture.width, texture.height)
		: makeImageMips(pixels, texture.width, texture.height, levels);
	return texture.viewMade(image);
}

// A compressed image, as makeBlockImage takes it; `levels` is any count up to the full chain. `size`
// is level 0's, the texture's own unless some finer levels are left out.
export function uploadBlocks(
	this texture: Texture, blocks: Readonly<Span<uint8>>, levels: int32, format: PixelFormat,
	size: TextureSize = { width: texture.width, height: texture.height },
): Result<int32, TextureError> {
	if (!blockFormatOn(format)) { return Result.err(TextureError.FormatNotSupported); }
	if ((blocks.length as int64) != blockImageBytes(format, size.width, size.height, levels)) {
		return Result.err(TextureError.BadSize);
	}
	requireVacant(texture, "uploadBlocks");
	const made: Result<int32, TextureError> = texture.viewMade(
		makeBlockImage(blocks, size.width, size.height, levels, format));
	if (made.ok) { texture.format = format; }
	return made;
}

// Level 0 of an image of `size` and `levels`, for a texture that keeps its own width and height, so
// what measures it in texels still does when the device holds fewer.
export function uploadSized(
	this texture: Texture, pixels: Readonly<Span<uint32>>, size: TextureSize, levels: int32,
): Result<int32, TextureError> {
	if ((pixels.length as int64) != mipChainWords(size.width, size.height, 1)) {
		return Result.err(TextureError.BadSize);
	}
	requireVacant(texture, "uploadSized");
	return texture.baseMade(makeImage(pixels, size.width, size.height, levels), levels);
}

// uploadSized of four half floats a texel; `linear` when their colour is linear light.
export function uploadHalves(
	this texture: Texture, halves: Readonly<Span<uint16>>, size: TextureSize, levels: int32, linear: boolean,
): Result<int32, TextureError> {
	if ((halves.length as int64) != mipChainWords(size.width, size.height, 1) * 4) {
		return Result.err(TextureError.BadSize);
	}
	if (levels > 1 && !formatRenderable(PixelFormat.Rgba16f)) { return Result.err(TextureError.FormatNotSupported); }
	requireVacant(texture, "uploadHalves");
	const made: Result<int32, TextureError> = texture.baseMade(makeHalfImage(halves, size.width, size.height, levels), levels);
	if (made.ok) {
		texture.format = PixelFormat.Rgba16f;
		texture.linear = linear;
	}
	return made;
}

function viewMade(this texture: Texture, image: ImageId): Result<int32, TextureError> {
	if (image == NO_IMAGE) { return Result.err(TextureError.ImageRefused); }
	const view: ImageViewId = makeTextureView(image);
	if (view == NO_VIEW) {
		destroyImage(image);
		return Result.err(TextureError.ViewRefused);
	}
	texture.image = image;
	texture.view = view;
	texture.generation = contextGeneration();
	return Result.ok(0);
}

function baseMade(
	this texture: Texture, image: ImageId, levels: int32,
): Result<int32, TextureError> {
	const made: Result<int32, TextureError> = texture.viewMade(image);
	if (made.ok) { texture.levelsUndrawn = levels > 1; }
	return made;
}

when (emcc && !voidDummy && !voidCpu) {
	import { makeExternalImage } from "./door";

	export function copyExternal(
		this texture: Texture, externalImage: int32, size: TextureSize, levels: int32,
	): Result<int32, TextureError> {
		requireVacant(texture, "copyExternal");
		return texture.baseMade(makeExternalImage(externalImage, size.width, size.height, levels), levels);
	}
}

function stopOnLost(texture: Texture): never {
	const remedy: string = texture.owned
		? "the texture has no realloc, so upload its pixels again"
		: "the adopted image died with it, so adopt the caller's new one";
	stop(`asView on a texture of GPU context ${texture.generation}; the context ` +
		`is now ${contextGeneration()} and ${remedy} (isLost tells when)`);
}

export function currentView(this texture: Texture): ImageViewId {
	if (texture.closed) { stopOnClosed("asView"); }
	if (!texture.holdsCurrent()) { return NO_VIEW; }
	if (texture.owned && (!imageAlive(texture.image) || !viewAlive(texture.view))) {
		stop("asView on a texture whose image or view was destroyed");
	}
	return texture.view;
}

export function asView(this texture: Texture): ImageViewId {
	texture.seen = KEPT_WHOLE;
	const current: ImageViewId = texture.currentView();
	if (current != NO_VIEW) { return current; }
	const realloc = texture.realloc;
	if (realloc === null) {
		if (texture.view == NO_VIEW) {
			stop(`asView on a ${texture.width}x${texture.height} texture with ` +
				"no pixels uploaded and no realloc");
		} else {
			stopOnLost(texture);
		}
	} else {
		forgetHandles(texture);
		realloc(texture);
	}
	if (!texture.holdsCurrent()) {
		stop(`a ${texture.width}x${texture.height} texture's realloc returned ` +
			"without uploading pixels");
	}
	return texture.view;
}

export struct DetachedHandles {
	image: ImageId;
	view: ImageViewId;
	generation: int32;
}

// The inverse of `adopt`: the caller takes the texture's handles and destroys nothing, and the
// texture is closed as `close` leaves it. An adopted texture, which `close` never destroys,
// returns the handles it was given. A texture lost to a newer context returns its stale
// handles, so `generation` != `contextGeneration()` tells the caller they name nothing now.
export function detach(this texture: Texture): DetachedHandles {
	if (texture.closed) { stopOnClosed("detach"); }
	const handles: DetachedHandles = {
		image: texture.image,
		view: texture.view,
		generation: texture.generation,
	};
	forgetHandles(texture);
	texture.realloc = null;
	texture.closed = true;
	return handles;
}

export function close(this texture: Texture): void {
	if (texture.closed) { stopOnClosed("close"); }
	releaseCurrent(texture);
	texture.realloc = null;
	texture.closed = true;
}
