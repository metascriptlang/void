import {
	GPUExtent3D,
	GPUTextureFormat,
	TextureFormatFacts,
	alignedToBlock,
	isCompressedFormat,
	textureFormatFacts,
} from "../../webgpu/types.ms";
import { stop } from "../stop";
import { PixelFormat, textureFormatOf } from "./pixelFormat";

export function fullMipChain(largest: int32): int32 {
	let levels = 1;
	for (let size = largest; size > 1; size = size / 2) { levels++; }
	return levels;
}

export function mipSide(size: int32, level: int32): int32 {
	return Math.max(1, size >> level);
}

export function texelBytes(format: GPUTextureFormat): int64 {
	if (format == "rgba8unorm" || format == "bgra8unorm" || format == "depth32float" ||
		format == "depth24plus-stencil8") { return 4; }
	if (format == "rgba16float" || format == "rg32float") { return 8; }
	if (format == "r8unorm") { return 1; }
	if (format == "r16float") { return 2; }
	if (format == "rg16float" || format == "r32float" || format == "rgb10a2unorm" ||
		format == "rg11b10ufloat") { return 4; }
	if (format == "rgba32float" || format == "rgba32uint") { return 16; }
	if (isCompressedFormat(format)) { stop("a texel of " + format + " has no whole number of bytes"); }
	stop("no texel size for texture format " + format);
}

// The bytes of every mip level of every layer; depth24plus-stencil8 counts its nominal 4 bytes,
// the backend picks the real layout.
export function textureBytes(format: GPUTextureFormat, size: GPUExtent3D, levels: int32): int64 {
	if (isCompressedFormat(format)) {
		return blockChainBytes(format, size.width, size.height, levels) * (size.depthOrArrayLayers as int64);
	}
	let texels: int64 = 0;
	for (let level = 0; level < levels; level++) {
		texels += (mipSide(size.width, level) as int64) * (mipSide(size.height, level) as int64) *
			(size.depthOrArrayLayers as int64);
	}
	return texels * texelBytes(format);
}

export function layerBytes(width: int32, height: int32, depth: int32, format: GPUTextureFormat): int64 {
	return (width as int64) * (height as int64) * (depth as int64) * texelBytes(format);
}

export function blockLevelBytes(facts: TextureFormatFacts, width: int32, height: int32): int64 {
	const columns: int32 = alignedToBlock(width, facts.blockSide) / facts.blockSide;
	const rows: int32 = alignedToBlock(height, facts.blockSide) / facts.blockSide;
	return (columns as int64) * (rows as int64) * (facts.blockBytes as int64);
}

function blockChainBytes(format: string, width: int32, height: int32, levels: int32): int64 {
	const facts = textureFormatFacts(format, "texture format", "door");
	let bytes: int64 = 0;
	for (let level = 0; level < levels; level++) {
		bytes += blockLevelBytes(facts, mipSide(width, level), mipSide(height, level));
	}
	return bytes;
}

// The bytes `levels` of a compressed or RGBA8 image take, back to back from level 0, or -1 when the size is
// not whole blocks or the chain has no such count of levels.
export function blockImageBytes(
	format: PixelFormat, width: int32, height: int32, levels: int32,
): int64 {
	const name = textureFormatOf(format);
	if (!isCompressedFormat(name) && format != PixelFormat.Rgba8) { stop(name + " is not a compressed format"); }
	const side: int32 = textureFormatFacts(name, "texture format", "door").blockSide;
	if (width <= 0 || height <= 0 || width % side != 0 || height % side != 0) { return -1; }
	if (levels < 1 || levels > fullMipChain(Math.max(width, height))) { return -1; }
	return blockChainBytes(name, width, height, levels);
}
