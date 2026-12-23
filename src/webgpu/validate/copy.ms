import { GPUBufferUsage, GPUTextureUsage } from "../types/constants.ms";
import {
	GPUExtent3D,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
} from "../types/descriptors.ms";
import { hasFlag } from "../types/flags.ms";
import { isCompressedFormat, isDepthFormat } from "../types/formats.ms";
import { GPUBuffer } from "../types/handles.ms";
import { refuse, stop } from "../types/stop.ms";
import { bufferRecords, textureRecords } from "../pool.ms";
import { record, slotIndex } from "../pool/handles.ms";
import { BufferRecord, TextureRecord } from "../pool/records.ms";
import {
	checkedBufferCopy,
	checkedDepthTexelCopy,
	checkedTexelCopyRegion,
	checkedTexelWritePitch,
	checkedTextureToTextureCopy,
} from "./copyRules.ms";

export function checkedCopyRegion<T>(
	member: string,
	texture: T,
	info: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	checkedTexelCopyRegion(
		member,
		texture.id,
		texture.width,
		texture.height,
		texture.mipLevels,
		texture.layers,
		texture.volume,
		info,
		size,
	);
}

export function copyBufferRefusal(call: string, buffer: BufferRecord, source: boolean): string {
	const side = source ? "source" : "destination";
	const flag = source ? GPUBufferUsage.COPY_SRC as int32 : GPUBufferUsage.COPY_DST as int32;
	if ((buffer.usage & flag) == 0) {
		return `${call} ${side}: GPUBuffer ${buffer.id} was created without ` +
			`${source ? "COPY_SRC" : "COPY_DST"}`;
	}
	if (buffer.mapMode != 0) { return `${call} ${side}: GPUBuffer ${buffer.id} is mapped`; }
	return "";
}

export function copyTextureRefusal(call: string, texture: TextureRecord, source: boolean): string {
	const side = source ? "source" : "destination";
	const flag = source ? GPUTextureUsage.COPY_SRC as int32 : GPUTextureUsage.COPY_DST as int32;
	if ((texture.usage & flag) == 0) {
		return `${call} ${side}: GPUTexture ${texture.id} was created without ` +
			`${source ? "COPY_SRC" : "COPY_DST"}`;
	}
	if (texture.swapchainView == 0 && texture.sampleCount != 1) {
		return `${call} ${side}: GPUTexture ${texture.id} is multisampled`;
	}
	return "";
}

export function checkedCopyBuffer(call: string, buffer: GPUBuffer, source: boolean): void {
	refuse(
		copyBufferRefusal(call, bufferRecords.slots[bufferRecords.slotIndex(buffer.id)], source),
	);
}

export function checkedCopyTexture(
	call: string,
	info: GPUTexelCopyTextureInfo,
	source: boolean,
	size: GPUExtent3D,
): void {
	const t = textureRecords.slotIndex(info.texture.id);
	refuse(copyTextureRefusal(call, textureRecords.slots[t], source));
	if (isCompressedFormat(textureRecords.slots[t].format)) {
		stop(
			`${call} of GPUTexture ${info.texture.id}, which is ` +
				`${textureRecords.slots[t].format}: Void ports only writeTexture for a ` +
				"compressed format",
		);
	}
	checkedCopyRegion(
		`${call} ${source ? "source" : "destination"}`,
		textureRecords.slots[t],
		info,
		size,
	);
}

export function checkedTextureWrite(
	destination: GPUTexelCopyTextureInfo,
	dataBytes: int64,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
	blockBytes: int32,
	blockSide: int32,
): int32 {
	const texture = textureRecords.record(destination.texture.id);
	const mip = destination.mipLevel;
	const halves = texture.volume && mip >= 0 && mip < texture.mipLevels;
	const layers = halves ? Math.max(1, texture.layers >> mip) : texture.layers;
	return checkedTexelWritePitch(
		texture.width,
		texture.height,
		texture.mipLevels,
		layers,
		blockBytes,
		blockSide,
		dataBytes,
		destination,
		layout,
		size,
	);
}

export function checkedDepthCopy(
	member: string,
	writes: boolean,
	copy: GPUTexelCopyTextureInfo,
	stencil: boolean,
	size: GPUExtent3D,
): void {
	const texture = textureRecords.record(copy.texture.id);
	checkedDepthTexelCopy(
		member,
		texture.id,
		texture.format,
		stencil,
		writes,
		texture.width,
		texture.height,
		copy.mipLevel,
		size,
	);
}

export function checkedExternalImageCopy(
	sourceId: int32,
	sourceWidth: int32,
	sourceHeight: int32,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const call = "copyExternalImageToTexture";
	checkedCopyTexture(call, destination, false, size);
	const texture = textureRecords.slots[textureRecords.slotIndex(destination.texture.id)];
	if (!hasFlag(texture.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32)) {
		stop(`${call} destination: GPUTexture ${texture.id} was created without RENDER_ATTACHMENT`);
	}
	if (texture.volume || texture.cube) {
		stop(`${call} destination: GPUTexture ${texture.id} is not a 2d texture`);
	}
	const format = texture.format;
	if (
		format != "rgba8unorm" &&
		format != "rgba8unorm-srgb" &&
		format != "bgra8unorm" &&
		format != "bgra8unorm-srgb"
	) {
		stop(
			`${call} destination: GPUTexture ${texture.id} is ${format}; Void copies an ` +
				"external image into rgba8unorm or bgra8unorm, with or without -srgb",
		);
	}
	if (size.depthOrArrayLayers != 1) {
		stop(`${call} size.depthOrArrayLayers ${size.depthOrArrayLayers}, which must be 1`);
	}
	if (size.width > sourceWidth || size.height > sourceHeight) {
		stop(
			`${call} of ${size.width}x${size.height} overruns external image ${sourceId}, ` +
				`${sourceWidth}x${sourceHeight}`,
		);
	}
}

export function checkedBufferToBuffer(
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): void {
	checkedCopyBuffer("copyBufferToBuffer", source, true);
	checkedCopyBuffer("copyBufferToBuffer", destination, false);
	checkedBufferCopy(
		source.id,
		bufferRecords.slots[bufferRecords.slotIndex(source.id)].size,
		sourceOffset,
		destination.id,
		bufferRecords.slots[bufferRecords.slotIndex(destination.id)].size,
		destinationOffset,
		size,
	);
}

export function checkedTextureToTexture(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	checkedCopyTexture("copyTextureToTexture", source, true, size);
	checkedCopyTexture("copyTextureToTexture", destination, false, size);
	const from = textureRecords.slotIndex(source.texture.id);
	const to = textureRecords.slotIndex(destination.texture.id);
	checkedTextureToTextureCopy(
		source,
		destination,
		size,
		textureRecords.slots[from].format,
		textureRecords.slots[to].format,
		textureRecords.slots[from].volume,
		textureRecords.slots[to].volume,
		isDepthFormat(textureRecords.slots[from].format),
		textureRecords.slots[from].width,
		textureRecords.slots[from].height,
	);
}
