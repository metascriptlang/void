import {
	GPUBuffer,
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyTextureInfo,
	checkedDepthTexelCopy,
	checkedTexelBufferLayout,
} from "../types.ms";
import { TextureRecord, bufferRecords, slotIndex, textureRecords } from "../pool.ms";
import { buffers, useBuffer } from "./buffer";
import { formatInfo } from "./conv";
import { beginFrame, commandBuffer } from "./frame";
import { stop } from "./stop";
import { TexelSource, blitIntoTexture, textures, useTexture } from "./texture";
import {
	mtlBlitBufferToBuffer,
	mtlBlitTextureToBuffer,
	mtlBlitTextureToTexture,
} from "./metal.h";

function copyDestinationBuffer(buffer: GPUBuffer): int32 {
	const index = bufferRecords.slotIndex(buffer.id);
	buffers[index].inPlace = true;
	return index;
}

function copyableTexture(info: GPUTexelCopyTextureInfo, member: string): int32 {
	const index = textureRecords.slotIndex(info.texture.id);
	if (textureRecords.slots[index].swapchainView != 0 && textures[index].native == null) {
		stop(`${member}: the swapchain texture has no back buffer to copy`);
	}
	return index;
}

function texelCopyBytes(
	texture: TextureRecord,
	member: string,
	writes: boolean,
	copy: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): int32 {
	const format = formatInfo(texture.format, "texture format");
	if (format.depth) {
		checkedDepthTexelCopy(
			member,
			texture.id,
			texture.format,
			format.stencil,
			writes,
			texture.width,
			texture.height,
			copy.mipLevel,
			size,
		);
	}
	return format.blockBytes;
}

export function copyBufferToBuffer(
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): void {
	const from = bufferRecords.slotIndex(source.id);
	const to = copyDestinationBuffer(destination);
	beginFrame();
	mtlBlitBufferToBuffer(
		commandBuffer,
		useBuffer(from),
		sourceOffset,
		useBuffer(to),
		destinationOffset,
		size,
	);
}

export function copyTextureToBuffer(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyBufferInfo,
	size: GPUExtent3D,
): void {
	const from = copyableTexture(source, "copyTextureToBuffer source");
	const to = copyDestinationBuffer(destination.buffer);
	const blockBytes = texelCopyBytes(
		textureRecords.slots[from],
		"copyTextureToBuffer source",
		false,
		source,
		size,
	);
	const bytesPerRow = checkedTexelBufferLayout(
		"copyTextureToBuffer destination",
		blockBytes,
		bufferRecords.slots[to].size,
		destination,
		size,
	);
	const rowsPerImage = destination.rowsPerImage == 0 ? size.height : destination.rowsPerImage;
	const bytesPerImage = (bytesPerRow as int64) * (rowsPerImage as int64);
	const volume = textureRecords.slots[from].volume;
	const images = volume ? 1 : size.depthOrArrayLayers;
	beginFrame();
	for (let i = 0; i < images; i++) {
		mtlBlitTextureToBuffer(
			commandBuffer,
			useTexture(from),
			volume ? 0 : source.origin.z + i,
			source.mipLevel,
			source.origin.x,
			source.origin.y,
			volume ? source.origin.z : 0,
			size.width,
			size.height,
			volume ? size.depthOrArrayLayers : 1,
			useBuffer(to),
			destination.offset + bytesPerImage * (i as int64),
			bytesPerRow,
			volume ? bytesPerImage as int32 : bytesPerRow * size.height,
		);
	}
}

export function copyBufferToTexture(
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const from = bufferRecords.slotIndex(source.buffer.id);
	const to = copyableTexture(destination, "copyBufferToTexture destination");
	const blockBytes = texelCopyBytes(
		textureRecords.slots[to],
		"copyBufferToTexture destination",
		true,
		destination,
		size,
	);
	const bytesPerRow = checkedTexelBufferLayout(
		"copyBufferToTexture source",
		blockBytes,
		bufferRecords.slots[from].size,
		source,
		size,
	);
	const rowsPerImage = source.rowsPerImage == 0 ? size.height : source.rowsPerImage;
	beginFrame();
	useTexture(to);
	const texels: TexelSource = {
		buffer: useBuffer(from),
		offset: source.offset,
		bytesPerRow: bytesPerRow,
		bytesPerImage: (bytesPerRow as int64) * (rowsPerImage as int64),
	};
	blitIntoTexture(commandBuffer, texels, to, destination, size);
}

export function copyTextureToTexture(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const from = copyableTexture(source, "copyTextureToTexture source");
	const to = copyableTexture(destination, "copyTextureToTexture destination");
	const volume = textureRecords.slots[from].volume;
	const images = volume ? 1 : size.depthOrArrayLayers;
	beginFrame();
	for (let i = 0; i < images; i++) {
		mtlBlitTextureToTexture(
			commandBuffer,
			useTexture(from),
			volume ? 0 : source.origin.z + i,
			source.mipLevel,
			source.origin.x,
			source.origin.y,
			volume ? source.origin.z : 0,
			size.width,
			size.height,
			volume ? size.depthOrArrayLayers : 1,
			useTexture(to),
			volume ? 0 : destination.origin.z + i,
			destination.mipLevel,
			destination.origin.x,
			destination.origin.y,
			volume ? destination.origin.z : 0,
		);
	}
}
