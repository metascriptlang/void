import { vulkanCopyBufferToImage, vulkanCopyImage, vulkanCopyImageToBuffer } from "../vulkan.h";
import {
	ACCESS_TRANSFER_WRITE,
	ASPECT_STENCIL,
	LAYOUT_TRANSFER_DST,
	STAGE_TRANSFER,
} from "../constants";
import { has, rowLength } from "../conv";
import { recordingSerial } from "../queue";
import { ResourceError, checked } from "../status";
import {
	StateTracker,
	copyFromBuffer,
	copyFromTexture,
	writeToBuffer,
	writeToTexture,
} from "../tracker";
import {
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTextureUsage,
	checkedDepthTexelCopy,
	checkedTexelBufferLayout,
	checkedTexelWritePitch,
	sizeInsideMip,
	stop,
} from "../../types.ms";
import { TextureRecord, bufferRecords, slotOf, textureRecords } from "../../pool.ms";
import { flush, flushTracker, queued } from "./barriers";
import { frameBase } from "./frameSlots";
import { TextureNative, VulkanResources } from "./state";
import { submit } from "./submission";
import { mappedWrite, upload } from "./upload";

// ANGLE turns such a copy on the CPU (FramebufferVk.cpp readPixels); no caller here reads a turned screen back.
function refuseTurned(r: VulkanResources, member: string, texture: TextureRecord): void {
	if (texture.swapchainView != 0 && r.canvasTurn != 0) {
		stop(`${member} is the swapchain, turned ${r.canvasTurn} degrees: copying it upright is not built`);
	}
}

function copiedTexel(ref r: VulkanResources, member: string, texture: TextureRecord, writes: boolean, mipLevel: int32, size: GPUExtent3D): int32 {
	const info = r.textures[slotOf(texture.id)].info;
	if (info.depth) {
		const stencil = (info.aspect & ASPECT_STENCIL) != 0;
		checkedDepthTexelCopy(member, texture.id, texture.format, stencil, writes, texture.width, texture.height, mipLevel, size);
	}
	return info.texelBytes;
}

function copyImageBuffer(
	buffer: uint64,
	offset: int64,
	bytesPerRow: int32,
	texelBytes: int32,
	rowsPerImage: int32,
	texture: TextureRecord,
	native: TextureNative,
	info: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
	toImage: boolean,
): Result<void, ResourceError> {
	const volume = texture.volume;
	const origin = info.origin;
	const images = size.depthOrArrayLayers;
	if (toImage) {
		const inside = sizeInsideMip(size, texture.width, texture.height, info);
		return checked(vulkanCopyBufferToImage(
			buffer,
			offset as uint64,
			rowLength(bytesPerRow, texelBytes) * (native.info.blockSide as uint32),
			rowsPerImage as uint32,
			native.native,
			native.info.aspect,
			info.mipLevel as uint32,
			origin.x,
			origin.y,
			volume ? origin.z : 0,
			(volume ? 0 : origin.z) as uint32,
			(volume ? 1 : images) as uint32,
			inside.width as uint32,
			inside.height as uint32,
			(volume ? images : 1) as uint32,
		));
	}
	return checked(vulkanCopyImageToBuffer(
		buffer,
		offset as uint64,
		rowLength(bytesPerRow, texelBytes),
		rowsPerImage as uint32,
		native.native,
		native.info.aspect,
		info.mipLevel as uint32,
		origin.x,
		origin.y,
		volume ? origin.z : 0,
		(volume ? 0 : origin.z) as uint32,
		(volume ? 1 : images) as uint32,
		size.width as uint32,
		size.height as uint32,
		(volume ? images : 1) as uint32,
	));
}

function recordBufferToImage(
	ref t: StateTracker,
	buffer: uint64,
	offset: int64,
	bytesPerRow: int32,
	texelBytes: int32,
	rowsPerImage: int32,
	texture: TextureRecord,
	native: TextureNative,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): Result<void, ResourceError> {
	copyFromBuffer(t, buffer);
	writeToTexture(t, native.native, destination.mipLevel, native.rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE, LAYOUT_TRANSFER_DST);
	try flushTracker(t);
	return copyImageBuffer(buffer, offset, bytesPerRow, texelBytes, rowsPerImage, texture, native, destination, size, true);
}

export function writeTexture<T>(
	ref r: VulkanResources,
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): Result<void, ResourceError> {
	const texture = textureRecords.record(destination.texture.id);
	if (!has(texture.usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(`writeTexture on GPUTexture ${texture.id}, created without COPY_DST`);
	}
	if (texture.sampleCount != 1) { stop(`writeTexture on GPUTexture ${texture.id}, which is multisampled`); }
	const texelBytes = copiedTexel(r, "writeTexture", texture, true, destination.mipLevel, size);
	const blockSide = r.textures[slotOf(texture.id)].info.blockSide;
	const mip = destination.mipLevel;
	const depth = texture.volume && mip >= 0 && mip < texture.mipLevels ? Math.max(1, texture.layers >> mip) : texture.layers;
	const sourcePitch = checkedTexelWritePitch(
		texture.width,
		texture.height,
		texture.mipLevels,
		depth,
		texelBytes,
		blockSide,
		(data.length as int64) * (sizeof T as int64),
		destination,
		layout,
		size,
	);
	const rowBytes = (size.width / blockSide * texelBytes) as uint64;
	const rows = (size.height / blockSide) as uint32;
	const images = size.depthOrArrayLayers;
	const rowsPerImage = (layout.rowsPerImage == 0 ? rows as int32 : layout.rowsPerImage) as uint64;
	const native = r.textures[slotOf(texture.id)];
	if (r.tracker.holdsWrite(native.native)) { try submit(r); }
	const staged = try upload(r, rowBytes * (rows as uint64) * (images as uint64));
	for (let image: int32 = 0; image < images; image++) {
		const at = staged.offset + rowBytes * (rows as uint64) * (image as uint64);
		const dataOffset = (layout.offset as uint64) + (sourcePitch as uint64) * rowsPerImage * (image as uint64);
		try mappedWrite(r, staged.memory, at, data, dataOffset, rowBytes, sourcePitch as uint64, rows);
	}
	return queued(r, recordBufferToImage(
		r.queue,
		staged.native,
		staged.offset as int64,
		rowBytes as int32,
		texelBytes,
		size.height,
		texture,
		native,
		destination,
		size,
	));
}

export function copyBufferToTexture(
	ref r: VulkanResources,
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): Result<void, ResourceError> {
	const from = bufferRecords.slotIndex(source.buffer.id);
	const texture = textureRecords.record(destination.texture.id);
	const texelBytes = copiedTexel(r, "copyBufferToTexture destination", texture, true, destination.mipLevel, size);
	const bytesPerRow = checkedTexelBufferLayout("copyBufferToTexture source", texelBytes, bufferRecords.slots[from].size, source, size);
	const rowsPerImage = source.rowsPerImage == 0 ? size.height : source.rowsPerImage;
	const native = r.textures[slotOf(texture.id)];
	const at = (r.buffers[from].frameBase(r) as int64) + source.offset;
	try recordBufferToImage(r.tracker, r.buffers[from].native, at, bytesPerRow, texelBytes, rowsPerImage, texture, native, destination, size);
	r.buffers[from].lastUse = recordingSerial(r.commandQueue);
	return Result.ok(null);
}

export function copyTextureToBuffer(
	ref r: VulkanResources,
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyBufferInfo,
	size: GPUExtent3D,
): Result<void, ResourceError> {
	const texture = textureRecords.record(source.texture.id);
	const target = bufferRecords.slotIndex(destination.buffer.id);
	refuseTurned(r, "copyTextureToBuffer source", texture);
	const texelBytes = copiedTexel(r, "copyTextureToBuffer source", texture, false, source.mipLevel, size);
	const bytesPerRow = checkedTexelBufferLayout("copyTextureToBuffer destination", texelBytes, bufferRecords.slots[target].size, destination, size);
	const rowsPerImage = destination.rowsPerImage == 0 ? size.height : destination.rowsPerImage;
	if (r.buffers[target].slice != 0) {
		stop(`copyTextureToBuffer into GPUBuffer ${destination.buffer.id}, a transient buffer whose bytes only writeBuffer sets`);
	}
	const native = r.textures[slotOf(texture.id)];
	copyFromTexture(r.tracker, native.native, source.mipLevel, native.rest);
	writeToBuffer(r.tracker, r.buffers[target].native, r.buffers[target].rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE);
	try flush(r);
	try copyImageBuffer(r.buffers[target].native, destination.offset, bytesPerRow, texelBytes, rowsPerImage, texture, native, source, size, false);
	r.buffers[target].lastUse = recordingSerial(r.commandQueue);
	return Result.ok(null);
}

export function copyTextureToTexture(
	ref r: VulkanResources,
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): Result<void, ResourceError> {
	if (source.texture.id == destination.texture.id) {
		stop(`copyTextureToTexture within GPUTexture ${source.texture.id} is not built on Vulkan`);
	}
	const fromRecord = textureRecords.record(source.texture.id);
	const toRecord = textureRecords.record(destination.texture.id);
	refuseTurned(r, "copyTextureToTexture source", fromRecord);
	const from = r.textures[slotOf(fromRecord.id)];
	const to = r.textures[slotOf(toRecord.id)];
	copyFromTexture(r.tracker, from.native, source.mipLevel, from.rest);
	writeToTexture(r.tracker, to.native, destination.mipLevel, to.rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE, LAYOUT_TRANSFER_DST);
	try flush(r);
	const images = size.depthOrArrayLayers;
	return checked(vulkanCopyImage(
		from.native,
		source.mipLevel as uint32,
		source.origin.x,
		source.origin.y,
		fromRecord.volume ? source.origin.z : 0,
		(fromRecord.volume ? 0 : source.origin.z) as uint32,
		to.native,
		destination.mipLevel as uint32,
		destination.origin.x,
		destination.origin.y,
		toRecord.volume ? destination.origin.z : 0,
		(toRecord.volume ? 0 : destination.origin.z) as uint32,
		from.info.aspect,
		(fromRecord.volume ? 1 : images) as uint32,
		size.width as uint32,
		size.height as uint32,
		(fromRecord.volume ? images : 1) as uint32,
	));
}
