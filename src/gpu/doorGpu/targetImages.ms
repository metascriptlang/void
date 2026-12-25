import { GPUTextureUsage } from "../../webgpu/types.ms";
import { colorTextureFormat, depthTextureFormat, requireRenderable } from "./deviceFormats";
import { makeTexture, noteArrayImage, noteCubeImage, texture2dSize } from "./images";
import { cubeSize } from "./layeredImages";
import { PixelFormat, isDepthFormat } from "./pixelFormat";
import { fullMipChain } from "./textureBytes";
import { ImageId, NO_IMAGE } from "../handles";

export function doorMakeTargetImage(
	width: int32, height: int32, format: int32, levels: int32 = 1,
): ImageId {
	if (width <= 0 || height <= 0 || levels < 1) { return NO_IMAGE; }
	if (levels > fullMipChain(Math.max(width, height))) { return NO_IMAGE; }
	const pixelFormat = format as PixelFormat;
	requireRenderable("makeTargetImage", pixelFormat);
	return makeTexture({
		label: isDepthFormat(pixelFormat) ? "makeTargetImage depth" : "makeTargetImage color",
		size: texture2dSize(width, height),
		format: isDepthFormat(pixelFormat)
			? depthTextureFormat(pixelFormat)
			: colorTextureFormat(pixelFormat),
		usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING |
			GPUTextureUsage.COPY_SRC,
		sampleCount: 1,
		mipLevelCount: levels,
	}, true).id as ImageId;
}

export function doorMakeCubeTargetImage(size: int32, levels: int32, format: int32): ImageId {
	const pixelFormat = format as PixelFormat;
	if (size <= 0 || levels < 1 || levels > fullMipChain(size) || isDepthFormat(pixelFormat)) {
		return NO_IMAGE;
	}
	requireRenderable("makeCubeTargetImage", pixelFormat);
	const texture = makeTexture({
		label: "makeCubeTargetImage",
		size: cubeSize(size),
		format: colorTextureFormat(pixelFormat),
		usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING |
			GPUTextureUsage.COPY_SRC,
		sampleCount: 1,
		mipLevelCount: levels,
	}, true);
	if (texture.id == 0) { return NO_IMAGE; }
	noteCubeImage(texture.id as ImageId);
	return texture.id as ImageId;
}

export function doorMakeArrayTargetImage(size: int32, layers: int32, format: int32): ImageId {
	const pixelFormat = format as PixelFormat;
	if (size <= 0 || layers < 1 || !isDepthFormat(pixelFormat)) { return NO_IMAGE; }
	const texture = makeTexture({
		label: "makeArrayTargetImage",
		size: { width: size, height: size, depthOrArrayLayers: layers },
		format: depthTextureFormat(pixelFormat),
		usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING,
		sampleCount: 1,
		textureBindingViewDimension: "2d-array",
	}, true);
	if (texture.id == 0) { return NO_IMAGE; }
	noteArrayImage(texture.id as ImageId);
	return texture.id as ImageId;
}
