import {
	GPUBuffer,
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyTextureInfo,
	checkedDepthTexelCopy,
	checkedTexelBufferLayout,
} from "../types.ms";
import { bufferRecords, slotIndex, textureRecords } from "../pool.ms";
import { buffers } from "./buffer";
import { copyBytes, zeroBytes } from "./bytes.ms";
import { formatInfo } from "./conv";

function texelCopyBytes(index: int32, member: string, writes: boolean, copy: GPUTexelCopyTextureInfo, size: GPUExtent3D): int32 {
	const format = formatInfo(textureRecords.slots[index].format, "texture format");
	if (format.depth) {
		checkedDepthTexelCopy(
			member,
			textureRecords.slots[index].id,
			textureRecords.slots[index].format,
			format.stencil,
			writes,
			textureRecords.slots[index].width,
			textureRecords.slots[index].height,
			copy.mipLevel,
			size,
		);
	}
	return format.blockBytes;
}

export function copyBufferToBuffer(source: GPUBuffer, sourceOffset: int64, destination: GPUBuffer, destinationOffset: int64, size: int64): void {
	const from = bufferRecords.slotIndex(source.id);
	const to = bufferRecords.slotIndex(destination.id);
	copyBytes(buffers[to].bytes, destinationOffset, buffers[from].bytes, sourceOffset, size);
}

export function copyTextureToBuffer(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyBufferInfo, size: GPUExtent3D): void {
	const from = textureRecords.slotIndex(source.texture.id);
	const to = bufferRecords.slotIndex(destination.buffer.id);
	const blockBytes = texelCopyBytes(from, "copyTextureToBuffer source", false, source, size);
	const bytesPerRow = checkedTexelBufferLayout("copyTextureToBuffer destination", blockBytes, bufferRecords.slots[to].size, destination, size);
	const rowsPerImage = destination.rowsPerImage == 0 ? size.height : destination.rowsPerImage;
	const imageBytes = (bytesPerRow as int64) * (rowsPerImage as int64);
	const rowBytes = (size.width as int64) * (blockBytes as int64);
	for (let i = 0; i < size.depthOrArrayLayers; i++) {
		for (let y = 0; y < size.height; y++) {
			const offset = destination.offset + imageBytes * (i as int64) + (bytesPerRow as int64) * (y as int64);
			zeroBytes(buffers[to].bytes, offset, rowBytes);
		}
	}
}

export function copyBufferToTexture(source: GPUTexelCopyBufferInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	const from = bufferRecords.slotIndex(source.buffer.id);
	const to = textureRecords.slotIndex(destination.texture.id);
	const blockBytes = texelCopyBytes(to, "copyBufferToTexture destination", true, destination, size);
	checkedTexelBufferLayout("copyBufferToTexture source", blockBytes, bufferRecords.slots[from].size, source, size);
}

export function copyTextureToTexture(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	const from = textureRecords.slotIndex(source.texture.id);
	const to = textureRecords.slotIndex(destination.texture.id);
}
