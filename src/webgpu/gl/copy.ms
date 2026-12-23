import {
	GPUBuffer,
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyTextureInfo,
	checkedDepthTexelCopy,
	checkedTexelBufferLayout,
} from "../types.ms";
import { bufferRecords, slotIndex, textureRecords } from "../pool.ms";
import { bufferName, buffers, claimBufferCopy, uploadBytes } from "./buffer";
import { cacheBindTextureSampler, cacheRestoreUnit0, cacheStoreUnit0, cacheUnpack } from "./cache";
import { GL_TEXTURE_CUBE_MAP } from "./constants";
import { FormatInfo } from "./conv";
import { deferGlErrorCheck } from "./errors";
import { readFramebuffer } from "./framebuffer";
import { checkDepthReadback } from "./profile";
import { stop } from "./stop";
import { imageTarget, rotateOnWholeWrite, textureName, textures } from "./texture";
import {
	oglCopyBufferDataUncached,
	oglCopyBytes,
	oglCopyTexels,
	oglGetBufferDataUncached,
	oglReadScreenRectUncached,
	oglReadTexelsToBufferUncached,
	oglTexSubImageFromBufferUncached,
} from "./glCalls";

function copyableBuffer(buffer: GPUBuffer, member: string): int32 {
	const index = bufferRecords.slotIndex(buffer.id);
	if (buffers[index].uniform) {
		stop(
			`${member}: GPUBuffer ${buffer.id} is a CPU shadow uniform block on gl and cannot be ` +
				"copied",
		);
	}
	return index;
}

function texelFormatOf(
	index: int32,
	member: string,
	writes: boolean,
	copy: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): FormatInfo {
	const info = textures[index].info;
	if (info.depth) {
		checkedDepthTexelCopy(
			member,
			textureRecords.slots[index].id,
			textureRecords.slots[index].format,
			info.stencil,
			writes,
			textureRecords.slots[index].width,
			textureRecords.slots[index].height,
			copy.mipLevel,
			size,
		);
	}
	return info;
}

export function copyBufferToBuffer(
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): void {
	const from = copyableBuffer(source, "copyBufferToBuffer source");
	const to = copyableBuffer(destination, "copyBufferToBuffer destination");
	if (from == to) {
		stop(
			`copyBufferToBuffer inside GPUBuffer ${source.id} is not ported to gl yet: a written ` +
				"buffer rotates its in-flight copies",
		);
	}
	claimBufferCopy(to, destinationOffset, size, "copyBufferToBuffer");
	oglCopyBufferDataUncached(
		bufferName(from),
		sourceOffset,
		bufferName(to),
		destinationOffset,
		size,
	);
	deferGlErrorCheck("copyBufferToBuffer", null);
}

struct TexelRows {
	buffer: int32;
	offset: int64;
	bytesPerRow: int32;
	imageBytes: int64;
	span: int64;
}

export function copyTextureToBuffer(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyBufferInfo,
	size: GPUExtent3D,
): void {
	const from = textureRecords.slotIndex(source.texture.id);
	const to = copyableBuffer(destination.buffer, "copyTextureToBuffer destination");
	const info = texelFormatOf(from, "copyTextureToBuffer source", false, source, size);
	checkDepthReadback(info);
	const bytesPerRow = checkedTexelBufferLayout(
		"copyTextureToBuffer destination",
		info.blockBytes,
		bufferRecords.slots[to].size,
		destination,
		size,
	);
	const rowsPerImage = destination.rowsPerImage == 0 ? size.height : destination.rowsPerImage;
	const imageBytes = (bytesPerRow as int64) * (rowsPerImage as int64);
	const span = imageBytes * ((size.depthOrArrayLayers - 1) as int64) +
		(bytesPerRow as int64) * ((size.height - 1) as int64) +
		((size.width * info.blockBytes) as int64);
	claimBufferCopy(to, destination.offset, span, "copyTextureToBuffer");
	deferGlErrorCheck("copyTextureToBuffer", null);
	const rows: TexelRows = {
		buffer: to,
		offset: destination.offset,
		bytesPerRow: bytesPerRow,
		imageBytes: imageBytes,
		span: span,
	};
	if (textureRecords.slots[from].swapchainView != 0) {
		readCanvas(from, info, source, size, rows);
	} else {
		readTexels(from, info, source, size, rows);
	}
}

function readCanvas(
	from: int32,
	info: FormatInfo,
	source: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
	rows: TexelRows,
): void {
	const format: string = textureRecords.slots[from].format;
	if (format != "rgba8unorm") {
		stop(
			"copyTextureToBuffer: the default framebuffer reads as RGBA bytes, which the canvas " +
				`format ${format} would mislabel`,
		);
	}
	const read = oglReadScreenRectUncached(
		source.origin.x,
		textureRecords.slots[from].height - (source.origin.y + size.height),
		size.width,
		size.height,
		info.pixelFormat,
		info.pixelType,
		rows.bytesPerRow / info.blockBytes,
		bufferName(rows.buffer),
		rows.offset,
	);
	if (read == 0) { stop("copyTextureToBuffer: glReadPixels of the default framebuffer failed"); }
	flipBufferRows(
		rows.buffer,
		rows.offset,
		rows.span,
		rows.bytesPerRow,
		size.width * info.blockBytes,
		size.height,
	);
}

function readTexels(
	from: int32,
	info: FormatInfo,
	source: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
	rows: TexelRows,
): void {
	for (let i = 0; i < size.depthOrArrayLayers; i++) {
		const read = oglReadTexelsToBufferUncached(
			readFramebuffer,
			textureName(from),
			textures[from].target,
			source.mipLevel,
			source.origin.z + i,
			source.origin.x,
			source.origin.y,
			size.width,
			size.height,
			info.pixelFormat,
			info.pixelType,
			rows.bytesPerRow / info.blockBytes,
			bufferName(rows.buffer),
			rows.offset + rows.imageBytes * (i as int64),
		);
		if (read == 0) {
			stop(
				`copyTextureToBuffer: ${textureRecords.slots[from].format} GPUTexture ` +
					`${source.texture.id} is not color-renderable on this GL target, so it ` +
					"cannot be read back",
			);
		}
		if (read < 0) {
			stop(
				"copyTextureToBuffer: this GL target has no read format for " +
					`${textureRecords.slots[from].format} GPUTexture ${source.texture.id}`,
			);
		}
	}
}

function flipBufferRows(
	index: int32,
	offset: int64,
	span: int64,
	rowStride: int32,
	rowBytes: int32,
	rows: int32,
): void {
	if (rows < 2) { return; }
	let bytes: Vec<uint8> = new Array(span);
	if (oglGetBufferDataUncached(bufferName(index), offset, bytes[0], span) == 0) {
		stop(
			"copyTextureToBuffer: this GL target cannot read the default framebuffer rows back " +
				"to flip them",
		);
	}
	let swap: Vec<uint8> = new Array(rowBytes);
	for (let top = 0; top < rows - 1 - top; top++) {
		const upper = (top as int64) * (rowStride as int64);
		const lower = ((rows - 1 - top) as int64) * (rowStride as int64);
		oglCopyBytes(swap[0], 0, bytes[upper], rowBytes as int64);
		oglCopyBytes(bytes[0], upper, bytes[lower], rowBytes as int64);
		oglCopyBytes(bytes[0], lower, swap[0], rowBytes as int64);
	}
	uploadBytes(index, offset, bytes);
}

export function copyBufferToTexture(
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const from = copyableBuffer(source.buffer, "copyBufferToTexture source");
	const to = textureRecords.slotIndex(destination.texture.id);
	const info = texelFormatOf(to, "copyBufferToTexture destination", true, destination, size);
	const bytesPerRow = checkedTexelBufferLayout(
		"copyBufferToTexture source",
		info.blockBytes,
		bufferRecords.slots[from].size,
		source,
		size,
	);
	const rowsPerImage = source.rowsPerImage == 0 ? size.height : source.rowsPerImage;
	const imageBytes = (bytesPerRow as int64) * (rowsPerImage as int64);
	rotateOnWholeWrite(to, size);
	const target = textures[to].target;
	const first = destination.origin.z;
	cacheStoreUnit0();
	cacheBindTextureSampler(0, target, textureName(to), 0);
	cacheUnpack(target, bytesPerRow / info.blockBytes, rowsPerImage);
	const cube = target == GL_TEXTURE_CUBE_MAP;
	const count = size.depthOrArrayLayers;
	for (let call = 0; call < (cube ? count : 1); call++) {
		oglTexSubImageFromBufferUncached(
			imageTarget(target, first + call),
			destination.mipLevel,
			destination.origin.x,
			destination.origin.y,
			cube ? 0 : first,
			size.width,
			size.height,
			cube ? 1 : count,
			info.pixelFormat,
			info.pixelType,
			bufferName(from),
			source.offset + imageBytes * (call as int64),
		);
	}
	cacheRestoreUnit0();
	deferGlErrorCheck("copyBufferToTexture", null);
}

export function copyTextureToTexture(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const from = textureRecords.slotIndex(source.texture.id);
	const to = textureRecords.slotIndex(destination.texture.id);
	if (textures[from].info.depth) {
		stop("copyTextureToTexture of a depth GPUTexture is not ported to gl yet");
	}
	if (textureRecords.slots[from].swapchainView != 0) {
		stop(
			"copyTextureToTexture from the swapchain texture: the default framebuffer reads only " +
				"into a buffer on gl",
		);
	}
	if (from != to) { rotateOnWholeWrite(to, size); }
	const fromFormat: string = textureRecords.slots[from].format;
	deferGlErrorCheck("copyTextureToTexture", null);
	cacheStoreUnit0();
	cacheBindTextureSampler(0, textures[to].target, textureName(to), 0);
	const copied = oglCopyTexels(
		readFramebuffer,
		textureName(from),
		textures[from].target,
		source.mipLevel,
		source.origin.z,
		source.origin.x,
		source.origin.y,
		textures[to].target,
		destination.mipLevel,
		destination.origin.x,
		destination.origin.y,
		destination.origin.z,
		size.width,
		size.height,
		size.depthOrArrayLayers,
	);
	cacheRestoreUnit0();
	if (copied == 0) {
		stop(
			`copyTextureToTexture: ${fromFormat} GPUTexture ${source.texture.id} is not ` +
				"color-renderable on this GL target, so it cannot be copied",
		);
	}
	if (copied < 0) {
		stop(
			`copyTextureToTexture: this GL target refused the copy between ${fromFormat} ` +
				`GPUTexture ${source.texture.id} and ${destination.texture.id}`,
		);
	}
}
