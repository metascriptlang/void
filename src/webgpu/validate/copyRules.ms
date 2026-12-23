import {
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
} from "../types/descriptors.ms";
import { GPUTextureFormat } from "../types/names.ms";
import { refuse, stop } from "../types/stop.ms";

export function alignedToBlock(texels: int32, blockSide: int32): int32 {
	return (texels + blockSide - 1) / blockSide * blockSide;
}

// WebGPU copies whole blocks, so a copy of a compressed mip smaller than a block names the block's
// size; Metal, Vulkan and GL take the mip's own size there (Dawn ClampToMipLevelVirtualSize).
export function sizeInsideMip(
	size: GPUExtent3D,
	width: int32,
	height: int32,
	destination: GPUTexelCopyTextureInfo,
): GPUExtent3D {
	const mipWidth = Math.max(1, width >> destination.mipLevel);
	const mipHeight = Math.max(1, height >> destination.mipLevel);
	return {
		width: Math.min(size.width, mipWidth - destination.origin.x),
		height: Math.min(size.height, mipHeight - destination.origin.y),
		depthOrArrayLayers: size.depthOrArrayLayers,
	};
}

// `width` and `height` are the texture's mip 0; the validator derives the destination mip's size.
// For a compressed format a row, bytesPerRow and rowsPerImage count rows of blocks, as WebGPU's do.
@noinline export function checkedTexelWritePitch(
	width: int32,
	height: int32,
	mipLevelCount: int32,
	arrayLayers: int32,
	blockBytes: int32,
	blockSide: int32,
	dataBytes: int64,
	destination: GPUTexelCopyTextureInfo,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): int32 {
	const id = destination.texture.id;
	const origin = destination.origin;
	const mip = destination.mipLevel;
	if (mip < 0 || mip >= mipLevelCount) {
		stop(
			`writeTexture destination.mipLevel ${mip} of GPUTexture ${id}, which has ` +
				`${mipLevelCount} mips`,
		);
	}
	const mipWidth = alignedToBlock(Math.max(1, width >> mip), blockSide);
	const mipHeight = alignedToBlock(Math.max(1, height >> mip), blockSide);
	if (
		origin.z < 0 ||
		size.depthOrArrayLayers <= 0 ||
		origin.z + size.depthOrArrayLayers > arrayLayers
	) {
		stop(
			`writeTexture origin.z ${origin.z} / size.depthOrArrayLayers ` +
				`${size.depthOrArrayLayers} overruns GPUTexture ${id}, which has ` +
				`${arrayLayers} layers`,
		);
	}
	if (size.width <= 0 || size.height <= 0) {
		stop(`writeTexture size ${size.width}x${size.height} needs a positive width and height`);
	}
	if (
		origin.x < 0 ||
		origin.y < 0 ||
		origin.x + size.width > mipWidth ||
		origin.y + size.height > mipHeight
	) {
		stop(
			`writeTexture of ${size.width}x${size.height} at origin ${origin.x},${origin.y} ` +
				`overruns mip ${mip} of GPUTexture ${id}, ${mipWidth}x${mipHeight}`,
		);
	}
	if (
		origin.x % blockSide != 0 ||
		origin.y % blockSide != 0 ||
		size.width % blockSide != 0 ||
		size.height % blockSide != 0
	) {
		stop(
			`writeTexture of ${size.width}x${size.height} at origin ${origin.x},${origin.y} on ` +
				`GPUTexture ${id} is not whole ${blockSide}x${blockSide} blocks`,
		);
	}
	const rowBytes = size.width / blockSide * blockBytes;
	const rows = size.height / blockSide;
	const bytesPerRow = layout.bytesPerRow == 0 ? rowBytes : layout.bytesPerRow;
	if (bytesPerRow < rowBytes) {
		stop(`writeTexture bytesPerRow ${bytesPerRow} is below a row of ${rowBytes}`);
	}
	if (bytesPerRow % blockBytes != 0) {
		stop(
			`writeTexture bytesPerRow ${bytesPerRow} is not a whole number of ` +
				`${blockBytes}-byte ${blockSide == 1 ? "texels" : "blocks"}`,
		);
	}
	if (size.depthOrArrayLayers > 1 && layout.rowsPerImage < rows) {
		stop(
			`writeTexture rowsPerImage ${layout.rowsPerImage} is below the copy height ${rows} ` +
				`of ${size.depthOrArrayLayers} images`,
		);
	}
	const imageBytes = (bytesPerRow as int64) * (layout.rowsPerImage as int64);
	const needed = layout.offset +
		imageBytes * ((size.depthOrArrayLayers - 1) as int64) +
		(bytesPerRow as int64) * ((rows - 1) as int64) +
		(rowBytes as int64);
	if (layout.offset < 0 || needed > dataBytes) {
		stop(`writeTexture needs ${needed} bytes of data and was given ${dataBytes}`);
	}
	return bytesPerRow;
}

export function bufferCopyRefusal(
	sourceId: uint32,
	sourceSize: int64,
	sourceOffset: int64,
	destinationId: uint32,
	destinationSize: int64,
	destinationOffset: int64,
	size: int64,
): string {
	if (size < 0 || size % 4 != 0) {
		return `copyBufferToBuffer size ${size} is not a non-negative multiple of 4`;
	}
	if (sourceOffset < 0 || sourceOffset % 4 != 0) {
		return `copyBufferToBuffer sourceOffset ${sourceOffset} is not a non-negative multiple ` +
			"of 4";
	}
	if (destinationOffset < 0 || destinationOffset % 4 != 0) {
		return `copyBufferToBuffer destinationOffset ${destinationOffset} is not a non-negative ` +
			"multiple of 4";
	}
	if (sourceOffset + size > sourceSize) {
		return `copyBufferToBuffer of ${size} bytes at sourceOffset ${sourceOffset} overruns ` +
			`GPUBuffer ${sourceId} of ${sourceSize}`;
	}
	if (destinationOffset + size > destinationSize) {
		return `copyBufferToBuffer of ${size} bytes at destinationOffset ${destinationOffset} ` +
			`overruns GPUBuffer ${destinationId} of ${destinationSize}`;
	}
	if (
		sourceId == destinationId &&
		sourceOffset < destinationOffset + size &&
		destinationOffset < sourceOffset + size
	) {
		return `copyBufferToBuffer ranges overlap inside GPUBuffer ${sourceId}`;
	}
	return "";
}

@noinline export function checkedBufferCopy(
	sourceId: uint32,
	sourceSize: int64,
	sourceOffset: int64,
	destinationId: uint32,
	destinationSize: int64,
	destinationOffset: int64,
	size: int64,
): void {
	refuse(
		bufferCopyRefusal(
			sourceId,
			sourceSize,
			sourceOffset,
			destinationId,
			destinationSize,
			destinationOffset,
			size,
		),
	);
}

// `width`/`height` are mip 0; `arrayLayers` is the layer count of a 2d texture and the depth of a
// 3d one.
@noinline export function checkedTexelCopyRegion(
	member: string,
	id: uint32,
	width: int32,
	height: int32,
	mipLevelCount: int32,
	arrayLayers: int32,
	volume: boolean,
	info: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const origin = info.origin;
	const mip = info.mipLevel;
	if (mip < 0 || mip >= mipLevelCount) {
		stop(`${member}.mipLevel ${mip} of GPUTexture ${id}, which has ${mipLevelCount} mips`);
	}
	const mipWidth = Math.max(1, width >> mip);
	const mipHeight = Math.max(1, height >> mip);
	const depth = volume ? Math.max(1, arrayLayers >> mip) : arrayLayers;
	if (
		origin.z < 0 || size.depthOrArrayLayers <= 0 || origin.z + size.depthOrArrayLayers > depth
	) {
		stop(
			`${member} origin.z ${origin.z} / size.depthOrArrayLayers ` +
				`${size.depthOrArrayLayers} overruns GPUTexture ${id}, which has ${depth} ` +
				`layers at mip ${mip}`,
		);
	}
	if (size.width <= 0 || size.height <= 0) {
		stop(`${member} size ${size.width}x${size.height} needs a positive width and height`);
	}
	if (
		origin.x < 0 ||
		origin.y < 0 ||
		origin.x + size.width > mipWidth ||
		origin.y + size.height > mipHeight
	) {
		stop(
			`${member} of ${size.width}x${size.height} at origin ${origin.x},${origin.y} ` +
				`overruns mip ${mip} of GPUTexture ${id}, ${mipWidth}x${mipHeight}`,
		);
	}
}

// WebGPU copies a depth aspect only whole and only for depth16unorm (both ways) and depth32float
// (out); a combined depth-stencil format needs an aspect, which GPUTexelCopyTextureInfo does not
// carry.
@noinline export function checkedDepthTexelCopy(
	member: string,
	id: uint32,
	format: GPUTextureFormat,
	stencil: boolean,
	writes: boolean,
	width: int32,
	height: int32,
	mipLevel: int32,
	size: GPUExtent3D,
): void {
	const name: string = format;
	if (stencil) {
		stop(
			`${member}: ${name} GPUTexture ${id} has no single copyable aspect, and ` +
				"GPUTexelCopyTextureInfo names none",
		);
	}
	if (writes && name == "depth32float") {
		stop(`${member}: depth32float GPUTexture ${id} is not a valid copy destination in WebGPU`);
	}
	if (
		size.width != Math.max(1, width >> mipLevel) ||
		size.height != Math.max(1, height >> mipLevel)
	) {
		stop(`${member}: a depth GPUTexture ${id} is copied as a whole subresource in WebGPU`);
	}
}

// The buffer side of a texture<->buffer copy; returns the effective bytesPerRow.
@noinline export function checkedTexelBufferLayout(
	member: string,
	blockBytes: int32,
	bufferSize: int64,
	info: GPUTexelCopyBufferInfo,
	size: GPUExtent3D,
): int32 {
	const id = info.buffer.id;
	const rowBytes = size.width * blockBytes;
	if (info.bytesPerRow != 0 && info.bytesPerRow % 256 != 0) {
		stop(`${member}.bytesPerRow ${info.bytesPerRow} is not a multiple of 256`);
	}
	if ((size.height > 1 || size.depthOrArrayLayers > 1) && info.bytesPerRow == 0) {
		stop(`${member}.bytesPerRow is required when the copy spans more than one row`);
	}
	const bytesPerRow = info.bytesPerRow == 0 ? rowBytes : info.bytesPerRow;
	if (bytesPerRow < rowBytes) {
		stop(`${member}.bytesPerRow ${bytesPerRow} is below a row of ${rowBytes}`);
	}
	if (info.offset < 0 || info.offset % blockBytes != 0) {
		stop(
			`${member}.offset ${info.offset} is not a non-negative multiple of the ` +
				`${blockBytes}-byte texel`,
		);
	}
	if (info.rowsPerImage != 0 && info.rowsPerImage < size.height) {
		stop(`${member}.rowsPerImage ${info.rowsPerImage} is below the copy height ${size.height}`);
	}
	if (size.depthOrArrayLayers > 1 && info.rowsPerImage == 0) {
		stop(`${member}.rowsPerImage is required when the copy spans more than one image`);
	}
	const rowsPerImage = info.rowsPerImage == 0 ? size.height : info.rowsPerImage;
	const needed = info.offset +
		(bytesPerRow as int64) *
			(rowsPerImage as int64) *
			((size.depthOrArrayLayers - 1) as int64) +
		(bytesPerRow as int64) * ((size.height - 1) as int64) +
		(rowBytes as int64);
	if (needed > bufferSize) {
		stop(`${member} needs ${needed} bytes and GPUBuffer ${id} has ${bufferSize}`);
	}
	return bytesPerRow;
}

// `from*` describe the source texture at mip 0; the regions are already bounds-checked by
// checkedTexelCopyRegion.
@noinline export function checkedTextureToTextureCopy(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
	fromFormat: GPUTextureFormat,
	toFormat: GPUTextureFormat,
	fromVolume: boolean,
	toVolume: boolean,
	fromDepth: boolean,
	fromWidth: int32,
	fromHeight: int32,
): void {
	const fromName: string = fromFormat;
	const toName: string = toFormat;
	if (fromName != toName) {
		stop(`copyTextureToTexture between formats '${fromName}' and '${toName}'`);
	}
	if (fromVolume != toVolume) { stop("copyTextureToTexture between a 3d and a 2d GPUTexture"); }
	const mipWidth = Math.max(1, fromWidth >> source.mipLevel);
	const mipHeight = Math.max(1, fromHeight >> source.mipLevel);
	if (fromDepth && (size.width != mipWidth || size.height != mipHeight)) {
		stop(
			`copyTextureToTexture of depth GPUTexture ${source.texture.id} copies a whole ` +
				"subresource in WebGPU",
		);
	}
	if (
		source.texture.id == destination.texture.id &&
		source.mipLevel == destination.mipLevel &&
		source.origin.z < destination.origin.z + size.depthOrArrayLayers &&
		destination.origin.z < source.origin.z + size.depthOrArrayLayers &&
		source.origin.x < destination.origin.x + size.width &&
		destination.origin.x < source.origin.x + size.width &&
		source.origin.y < destination.origin.y + size.height &&
		destination.origin.y < source.origin.y + size.height
	) {
		stop(
			`copyTextureToTexture regions overlap inside mip ${source.mipLevel} of GPUTexture ` +
				`${source.texture.id}`,
		);
	}
}
