import { writeTexture } from "../../webgpu/device.ms";
import {
	GPUTextureFormat,
	GPUTextureUsage,
	alignedToBlock,
	textureFormatFacts,
} from "../../webgpu/types.ms";
import { writeQueue } from "./frame";
import { makeImageOf, makeTexture, texture2dSize } from "./images";
import { PixelFormat, textureFormatOf } from "./pixelFormat";
import {
	blockImageBytes,
	blockLevelBytes,
	fullMipChain,
	mipSide,
	textureBytes,
} from "./textureBytes";
import { ImageId, NO_IMAGE } from "../handles";

// The usage of an image whose levels past the first are drawn after its upload.
function imageUsage(levels: int32): int32 {
	const sampled = GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST;
	return levels > 1
		? sampled | GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC
		: sampled;
}

// Levels past the first start empty; whoever asks for them draws them through doorMakeLevelView.
export function doorMakeImage(
	rgba: Readonly<Span<uint32>>, width: int32, height: int32, levels: int32 = 1,
): ImageId {
	if (width <= 0 || height <= 0 || rgba.length != (width as int64) * (height as int64)) {
		return NO_IMAGE;
	}
	return makeImageOf({
		label: "makeImage",
		size: texture2dSize(width, height),
		format: "rgba8unorm",
		usage: imageUsage(levels),
		sampleCount: 1,
		mipLevelCount: levels,
	}, rgba);
}

// Four half floats a texel. Every backend samples and filters them; levels past the first are
// drawn, so ask doorFormatRenderable about PixelFormat.Rgba16f before more than one.
export function doorMakeHalfImage(
	halves: Readonly<Span<uint16>>, width: int32, height: int32, levels: int32 = 1,
): ImageId {
	if (width <= 0 || height <= 0) { return NO_IMAGE; }
	if (halves.length != (width as int64) * (height as int64) * 4) { return NO_IMAGE; }
	return makeImageOf({
		label: "makeHalfImage",
		size: texture2dSize(width, height),
		format: "rgba16float",
		usage: imageUsage(levels),
		sampleCount: 1,
		mipLevelCount: levels,
	}, halves);
}

when (emcc && !voidDummy) {
	import { copyExternalImageToTexture } from "../../webgpu/device.ms";

	export function doorMakeExternalImage(
		externalImage: int32, width: int32, height: int32, levels: int32 = 1,
	): ImageId {
		if (width <= 0 || height <= 0) { return NO_IMAGE; }
		const texture = makeTexture({
			label: "makeExternalImage",
			size: texture2dSize(width, height),
			format: "rgba8unorm",
			usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST |
				GPUTextureUsage.COPY_SRC | GPUTextureUsage.RENDER_ATTACHMENT,
			sampleCount: 1,
			mipLevelCount: levels,
		}, false);
		if (texture.id == 0) { return NO_IMAGE; }
		writeQueue().copyExternalImageToTexture(
			{ id: externalImage },
			{ texture, mipLevel: 0, origin: { x: 0, y: 0, z: 0 } },
			texture2dSize(width, height),
		);
		return texture.id as ImageId;
	}
}

// `data` holds the levels back to back, level 0 first, each a whole number of the format's blocks.
function makeChainOf<T>(
	label: string,
	format: GPUTextureFormat,
	width: int32,
	height: int32,
	levels: int32,
	data: Readonly<Span<T>>,
): ImageId {
	const texture = makeTexture({
		label,
		size: texture2dSize(width, height),
		format,
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		mipLevelCount: levels,
	}, false);
	if (texture.id == 0) { return NO_IMAGE; }
	const facts = textureFormatFacts(format, "texture format", "door");
	let offset: int64 = 0;
	for (let level = 0; level < levels; level++) {
		const w: int32 = alignedToBlock(mipSide(width, level), facts.blockSide);
		const h: int32 = alignedToBlock(mipSide(height, level), facts.blockSide);
		writeQueue().writeTexture(
			{ texture, mipLevel: level },
			data,
			{
				offset,
				bytesPerRow: w / facts.blockSide * facts.blockBytes,
				rowsPerImage: h / facts.blockSide,
			},
			texture2dSize(w, h),
		);
		offset += blockLevelBytes(facts, w, h);
	}
	return texture.id as ImageId;
}

export function doorMakeImageMips(
	rgba: Readonly<Span<uint32>>, width: int32, height: int32, levels: int32,
): ImageId {
	if (width <= 0 || height <= 0 || levels < 1) { return NO_IMAGE; }
	if (levels != 1 && levels != fullMipChain(Math.max(width, height))) { return NO_IMAGE; }
	const bytes: int64 = textureBytes("rgba8unorm", texture2dSize(width, height), levels);
	if ((rgba.length as int64) * 4 != bytes) { return NO_IMAGE; }
	return makeChainOf("makeImageMips", "rgba8unorm", width, height, levels, rgba);
}

// `blocks` holds the `levels` of a compressed image back to back, level 0 first, each level's size
// rounded up to whole blocks.
export function doorMakeBlockImage(
	blocks: Readonly<Span<uint8>>, width: int32, height: int32, levels: int32, format: PixelFormat,
): ImageId {
	const bytes: int64 = blockImageBytes(format, width, height, levels);
	if (bytes < 0 || (blocks.length as int64) != bytes) { return NO_IMAGE; }
	return makeChainOf("makeBlockImage", textureFormatOf(format), width, height, levels, blocks);
}
