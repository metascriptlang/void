import { GPUTextureUsage } from "../types/constants.ms";
import { GPUTextureDescriptor } from "../types/descriptors.ms";
import { GPUSupportedFeatures, GPUSupportedLimits, has } from "../types/deviceInfo.ms";
import { hasFlag } from "../types/flags.ms";
import { compressionFeature, isDepthFormat, textureFormatFacts } from "../types/formats.ms";
import { refuse } from "../types/stop.ms";
import { TextureRecord } from "../pool/records.ms";
import { cachedFeatures } from "./deviceFacts.ms";

// `limits` is the backend's own query. The rules run in the order a descriptor is read: size,
// layers, the mip chain the largest side allows, multisample, then format against dimension.
export function textureRefusal(
	descriptor: GPUTextureDescriptor,
	limits: GPUSupportedLimits,
): string {
	const texture = textureRecordOf(0, descriptor);
	const width = texture.width;
	const height = texture.height;
	const volume = texture.volume;
	if (width <= 0 || height <= 0) {
		return "GPUTextureDescriptor.size needs a positive width and height";
	}
	if (descriptor.size.depthOrArrayLayers < 0) {
		return "GPUTextureDescriptor.size.depthOrArrayLayers is negative";
	}
	const layers = texture.layers;
	const largestSide = volume
		? Math.max(Math.max(width, height), layers)
		: Math.max(width, height);
	const sideLimit = volume ? limits.maxTextureDimension3D : limits.maxTextureDimension2D;
	if (largestSide > sideLimit || (!volume && layers > limits.maxTextureArrayLayers)) {
		return `GPUTextureDescriptor.size ${width}x${height}x${layers} is over the limits ` +
			`${sideLimit} per side and ${limits.maxTextureArrayLayers} array layers`;
	}
	const mipLevels = texture.mipLevels;
	let possible = 1;
	while ((largestSide >> possible) > 0) { possible += 1; }
	if (mipLevels < 1 || mipLevels > possible) {
		return `GPUTextureDescriptor.mipLevelCount ${mipLevels} is outside 1..${possible} for a ` +
			`${width}x${height} texture`;
	}
	const sampleCount = texture.sampleCount;
	if (sampleCount > 1 && (volume || layers > 1 || mipLevels > 1)) {
		return "WebGPU allows a multisampled texture only as a 2d texture with one mip level " +
			"and one array layer";
	}
	if (sampleCount > 1 && !hasFlag(descriptor.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32)) {
		return "a multisampled texture must be a RENDER_ATTACHMENT";
	}
	if (volume && isDepthFormat(descriptor.format)) {
		return "WebGPU allows a depth or stencil format only on a 2d texture";
	}
	const transient = GPUTextureUsage.TRANSIENT_ATTACHMENT as int32;
	if (
		(descriptor.usage & transient) != 0 &&
		(
			volume ||
				descriptor.usage != (transient | (GPUTextureUsage.RENDER_ATTACHMENT as int32))
		)
	) {
		return "GPUTextureUsage TRANSIENT_ATTACHMENT combines only with RENDER_ATTACHMENT, on a " +
			"2d texture";
	}
	return "";
}

export function textureRecordOf(id: uint32, descriptor: GPUTextureDescriptor): TextureRecord {
	const width = descriptor.size.width;
	const height = descriptor.size.height;
	const dimension = descriptor.dimension;
	const volume = dimension == "3d";
	const layers = descriptor.size.depthOrArrayLayers == 0 ? 1 : descriptor.size.depthOrArrayLayers;
	const sampleCount = descriptor.sampleCount == 0 ? 1 : descriptor.sampleCount;
	return {
		id: id,
		width: width,
		height: height,
		format: descriptor.format,
		usage: descriptor.usage,
		sampleCount: sampleCount,
		mipLevels: descriptor.mipLevelCount == 0 ? 1 : descriptor.mipLevelCount,
		layers: layers,
		volume: volume,
		cube: cubeCapable(volume, layers, width, height, descriptor.usage, sampleCount),
		arrayBinding: descriptor.textureBindingViewDimension == "2d-array",
		swapchainView: 0,
		readFrame: -1,
	};
}

// Dawn Texture.cpp:430-441: without texture-compression-unaligned level 0 is a multiple of the
// block.
export function compressedTextureRefusal(
	descriptor: GPUTextureDescriptor,
	features: GPUSupportedFeatures,
): string {
	const format: string = descriptor.format;
	const feature = compressionFeature(format);
	if (feature == null) { return ""; }
	if (!features.has(feature)) {
		return `texture format ${format} needs the feature ${feature}, which this device does ` +
			"not have";
	}
	const block = textureFormatFacts(format, "GPUTextureDescriptor.format", "device").blockSide;
	const width = descriptor.size.width;
	const height = descriptor.size.height;
	if (width % block != 0 || height % block != 0) {
		return `a texture of ${format}, ${width}x${height}, is not whole ${block}x${block} blocks`;
	}
	const drawn = (GPUTextureUsage.RENDER_ATTACHMENT as int32) |
		(GPUTextureUsage.STORAGE_BINDING as int32);
	if (
		descriptor.dimension == "3d" ||
		descriptor.sampleCount > 1 ||
		(descriptor.usage & drawn) != 0
	) {
		return `a texture of ${format} is 2d, single-sampled and only sampled and copied to`;
	}
	return "";
}

export function checkedTexture(descriptor: GPUTextureDescriptor, limits: GPUSupportedLimits): void {
	refuse(textureRefusal(descriptor, limits));
	refuse(compressedTextureRefusal(descriptor, cachedFeatures()));
}

export function cubeCapable(
	volume: boolean,
	layers: int32,
	width: int32,
	height: int32,
	usage: int32,
	sampleCount: int32,
): boolean {
	const sampled = hasFlag(usage, GPUTextureUsage.TEXTURE_BINDING as int32);
	return !volume && layers % 6 == 0 && width == height && sampled && sampleCount == 1;
}
