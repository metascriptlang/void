import { writeTexture } from "../../webgpu/device.ms";
import { GPUTextureUsage, alignedToBlock, textureFormatFacts } from "../../webgpu/types.ms";
import { device } from "./device";
import { writeQueue } from "./frame";
import { makeTexture, texture2dSize } from "./images";
import { PixelFormat, textureFormatOf } from "./pixelFormat";
import { blockImageBytes, blockLevelBytes, fullMipChain, mipSide } from "./textureBytes";

// The usage of an image whose levels past the first are drawn after its upload.
function imageUsage(levels: int32): int32 {
	const sampled = GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST;
	return levels > 1
		? sampled | GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC
		: sampled;
}

export function doorMakeImage(
	rgba: Readonly<Span<uint32>>, width: int32, height: int32, levels: int32 = 1,
): uint32 {
	if (width <= 0 || height <= 0 || rgba.length != (width as int64) * (height as int64)) {
		return 0;
	}
	const texture = makeTexture({
		label: "makeImage",
		size: texture2dSize(width, height),
		format: "rgba8unorm",
		usage: imageUsage(levels),
		sampleCount: 1,
		mipLevelCount: levels,
	}, false);
	if (texture.id == 0) { return 0; }
	writeQueue().writeTexture(
		{ texture },
		rgba,
		{ offset: 0, bytesPerRow: width * 4, rowsPerImage: height },
		texture2dSize(width, height),
	);
	return texture.id;
}

const HALF_TEXEL_BYTES: int32 = 8;

// Four half floats a texel. Every backend samples and filters them; levels past the first are drawn, so
// ask doorFormatRenderable before more than one.
export function doorMakeHalfImage(
	halves: Readonly<Span<uint16>>, width: int32, height: int32, levels: int32 = 1,
): uint32 {
	if (width <= 0 || height <= 0 || halves.length != (width as int64) * (height as int64) * 4) { return 0; }
	const texture = makeTexture({
		label: "makeHalfImage",
		size: texture2dSize(width, height),
		format: "rgba16float",
		usage: imageUsage(levels),
		sampleCount: 1,
		mipLevelCount: levels,
	}, false);
	if (texture.id == 0) { return 0; }
	device.queue.writeTexture(
		{ texture },
		halves,
		{ offset: 0, bytesPerRow: width * HALF_TEXEL_BYTES, rowsPerImage: height },
		texture2dSize(width, height),
	);
	return texture.id;
}

when (emcc && !voidDummy) {
	import { copyExternalImageToTexture } from "../../webgpu/device.ms";

	export function doorMakeExternalImage(
		externalImage: int32, width: int32, height: int32, levels: int32 = 1,
	): uint32 {
		if (width <= 0 || height <= 0) { return 0; }
		const texture = makeTexture({
			label: "makeExternalImage",
			size: texture2dSize(width, height),
			format: "rgba8unorm",
			usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC |
				GPUTextureUsage.RENDER_ATTACHMENT,
			sampleCount: 1,
			mipLevelCount: levels,
		}, false);
		if (texture.id == 0) { return 0; }
		writeQueue().copyExternalImageToTexture(
			{ id: externalImage },
			{ texture, mipLevel: 0, origin: { x: 0, y: 0, z: 0 } },
			texture2dSize(width, height),
		);
		return texture.id;
	}
}

export function doorMakeImageMips(
	rgba: Readonly<Span<uint32>>, width: int32, height: int32, levels: int32,
): uint32 {
	if (width <= 0 || height <= 0 || levels < 1) { return 0; }
	if (levels != 1 && levels != fullMipChain(width > height ? width : height)) { return 0; }
	let words: int64 = 0;
	for (let level = 0; level < levels; level++) {
		words += (mipSide(width, level) as int64) * (mipSide(height, level) as int64);
	}
	if (rgba.length != words) { return 0; }
	const texture = makeTexture({
		label: "makeImageMips",
		size: texture2dSize(width, height),
		format: "rgba8unorm",
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		mipLevelCount: levels,
	}, false);
	if (texture.id == 0) { return 0; }
	let offset: int64 = 0;
	for (let level = 0; level < levels; level++) {
		const w = mipSide(width, level);
		const h = mipSide(height, level);
		writeQueue().writeTexture(
			{ texture, mipLevel: level },
			rgba,
			{ offset: offset * 4, bytesPerRow: w * 4, rowsPerImage: h },
			texture2dSize(w, h),
		);
		offset += (w as int64) * (h as int64);
	}
	return texture.id;
}

export function doorMakeBlockImage(
	blocks: Readonly<Span<uint8>>, width: int32, height: int32, levels: int32, format: PixelFormat,
): uint32 {
	const bytes: int64 = blockImageBytes(format, width, height, levels);
	if (bytes < 0 || (blocks.length as int64) != bytes) { return 0; }
	const name = textureFormatOf(format);
	const facts = textureFormatFacts(name, "texture format", "door");
	const texture = makeTexture({
		label: "makeBlockImage",
		size: texture2dSize(width, height),
		format: name,
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		mipLevelCount: levels,
	}, false);
	if (texture.id == 0) { return 0; }
	let offset: int64 = 0;
	for (let level = 0; level < levels; level++) {
		const w: int32 = alignedToBlock(mipSide(width, level), facts.blockSide);
		const h: int32 = alignedToBlock(mipSide(height, level), facts.blockSide);
		writeQueue().writeTexture(
			{ texture, mipLevel: level },
			blocks,
			{
				offset: offset, bytesPerRow: w / facts.blockSide * facts.blockBytes,
				rowsPerImage: h / facts.blockSide,
			},
			texture2dSize(w, h),
		);
		offset += blockLevelBytes(facts, w, h);
	}
	return texture.id;
}
