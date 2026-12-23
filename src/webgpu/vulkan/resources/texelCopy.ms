import { vulkanCopyBufferToImage, vulkanCopyImage, vulkanCopyImageToBuffer } from "../vulkan.h";
import { ASPECT_STENCIL } from "../constants";
import { FormatInfo, rowLength } from "../conv";
import { ResourceError, checked } from "../status";
import {
	StateTracker,
	copyFromBuffer,
	copyFromTexture,
	copyToBuffer,
	copyToTexture,
} from "../tracker";
import {
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTextureUsage,
	checkedTexelBufferLayout,
	sizeInsideMip,
	stop,
} from "../../types.ms";
import { TextureRecord, bufferRecords, slotOf, textureRecords } from "../../pool.ms";
import { hasFlag } from "../../types/flags.ms";
import { checkedDepthCopy, checkedTextureWrite } from "../../validate/copy.ms";
import { flush, flushTracker, queued } from "./barriers";
import { noteBufferUse, refuseTransient } from "./buffer";
import { frameBase } from "./frameSlots";
import { TextureNative, VulkanResources } from "./state";
import { submit } from "./submission";
import { byteLength, mappedWrite, upload } from "./upload";

struct BufferTexels {
	buffer: uint64;
	offset: uint64;
	rowLength: uint32;
	imageHeight: uint32;
}

struct ImagePart {
	mip: uint32;
	x: int32;
	y: int32;
	z: int32;
	layer: uint32;
	layers: uint32;
	width: uint32;
	height: uint32;
	depth: uint32;
}

function imagePart(
	texture: TextureRecord,
	at: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): ImagePart {
	const volume = texture.volume;
	const images = size.depthOrArrayLayers;
	const inside = sizeInsideMip(size, texture.width, texture.height, at);
	return {
		mip: at.mipLevel as uint32,
		x: at.origin.x,
		y: at.origin.y,
		z: volume ? at.origin.z : 0,
		layer: (volume ? 0 : at.origin.z) as uint32,
		layers: (volume ? 1 : images) as uint32,
		width: inside.width as uint32,
		height: inside.height as uint32,
		depth: (volume ? images : 1) as uint32,
	};
}

function texelsPerRow(info: FormatInfo, bytesPerRow: int32): uint32 {
	return rowLength(bytesPerRow, info.texelBytes) * (info.blockSide as uint32);
}

// ANGLE turns such a copy on the CPU (FramebufferVk.cpp readPixels); no caller here reads a turned
// screen back.
function refuseTurned(r: VulkanResources, member: string, texture: TextureRecord): void {
	if (texture.swapchainView != 0 && r.canvasTurn != 0) {
		stop(
			`${member} is the swapchain, turned ${r.canvasTurn} degrees: copying it upright is ` +
				"not built",
		);
	}
}

function checkDepth(
	info: FormatInfo,
	member: string,
	writes: boolean,
	copy: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	if (!info.depth) { return; }
	checkedDepthCopy(member, writes, copy, (info.aspect & ASPECT_STENCIL) != 0, size);
}

function recordBufferToImage(
	ref t: StateTracker,
	source: BufferTexels,
	native: TextureNative,
	part: ImagePart,
): Result<void, ResourceError> {
	copyFromBuffer(t, source.buffer);
	copyToTexture(t, native.native, part.mip as int32, native.rest);
	try flushTracker(t);
	return checked(vulkanCopyBufferToImage(
		source.buffer,
		source.offset,
		source.rowLength,
		source.imageHeight,
		native.native,
		native.info.aspect,
		part.mip,
		part.x,
		part.y,
		part.z,
		part.layer,
		part.layers,
		part.width,
		part.height,
		part.depth,
	));
}

export function writeTexture<T>(
	ref r: VulkanResources,
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): Result<void, ResourceError> {
	const texture = textureRecords.record(destination.texture.id);
	if (!hasFlag(texture.usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(`writeTexture on GPUTexture ${texture.id}, created without COPY_DST`);
	}
	if (texture.sampleCount != 1) {
		stop(`writeTexture on GPUTexture ${texture.id}, which is multisampled`);
	}
	const native = r.textures[slotOf(texture.id)];
	const blockBytes = native.info.texelBytes;
	const blockSide = native.info.blockSide;
	checkDepth(native.info, "writeTexture", true, destination, size);
	const sourcePitch = checkedTextureWrite(
		destination,
		byteLength(data) as int64,
		layout,
		size,
		blockBytes,
		blockSide,
	) as uint64;
	const rowBytes = (size.width / blockSide * blockBytes) as uint64;
	const rows = (size.height / blockSide) as uint32;
	const images = size.depthOrArrayLayers;
	const imageBytes = rowBytes * (rows as uint64);
	const rowsPerImage = (layout.rowsPerImage == 0 ? rows as int32 : layout.rowsPerImage) as uint64;
	if (r.tracker.holdsWrite(native.native)) { try submit(r); }
	const staged = try upload(r, imageBytes * (images as uint64));
	for (let image: int32 = 0; image < images; image++) {
		const at = staged.offset + imageBytes * (image as uint64);
		const from = (layout.offset as uint64) + sourcePitch * rowsPerImage * (image as uint64);
		try mappedWrite(r, staged.memory, at, data, from, rowBytes, sourcePitch, rows);
	}
	const texels: BufferTexels = {
		buffer: staged.native,
		offset: staged.offset,
		rowLength: texelsPerRow(native.info, rowBytes as int32),
		imageHeight: size.height as uint32,
	};
	const part = imagePart(texture, destination, size);
	return queued(r, recordBufferToImage(r.queue, texels, native, part));
}

export function copyBufferToTexture(
	ref r: VulkanResources,
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): Result<void, ResourceError> {
	const from = bufferRecords.slotIndex(source.buffer.id);
	const texture = textureRecords.record(destination.texture.id);
	const native = r.textures[slotOf(texture.id)];
	checkDepth(native.info, "copyBufferToTexture destination", true, destination, size);
	const bytesPerRow = checkedTexelBufferLayout(
		"copyBufferToTexture source",
		native.info.texelBytes,
		bufferRecords.slots[from].size,
		source,
		size,
	);
	const rowsPerImage = source.rowsPerImage == 0 ? size.height : source.rowsPerImage;
	const texels: BufferTexels = {
		buffer: r.buffers[from].native,
		offset: r.buffers[from].frameBase(r) + (source.offset as uint64),
		rowLength: texelsPerRow(native.info, bytesPerRow),
		imageHeight: rowsPerImage as uint32,
	};
	try recordBufferToImage(r.tracker, texels, native, imagePart(texture, destination, size));
	noteBufferUse(r, from);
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
	const native = r.textures[slotOf(texture.id)];
	checkDepth(native.info, "copyTextureToBuffer source", false, source, size);
	const bytesPerRow = checkedTexelBufferLayout(
		"copyTextureToBuffer destination",
		native.info.texelBytes,
		bufferRecords.slots[target].size,
		destination,
		size,
	);
	const rowsPerImage = destination.rowsPerImage == 0 ? size.height : destination.rowsPerImage;
	refuseTransient(r, "copyTextureToBuffer", destination.buffer);
	const buffer = r.buffers[target].native;
	copyFromTexture(r.tracker, native.native, source.mipLevel, native.rest);
	copyToBuffer(r.tracker, buffer, r.buffers[target].rest);
	try flush(r);
	const part = imagePart(texture, source, size);
	try checked(vulkanCopyImageToBuffer(
		buffer,
		destination.offset as uint64,
		texelsPerRow(native.info, bytesPerRow),
		rowsPerImage as uint32,
		native.native,
		native.info.aspect,
		part.mip,
		part.x,
		part.y,
		part.z,
		part.layer,
		part.layers,
		part.width,
		part.height,
		part.depth,
	));
	noteBufferUse(r, target);
	return Result.ok(null);
}

export function copyTextureToTexture(
	ref r: VulkanResources,
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): Result<void, ResourceError> {
	if (source.texture.id == destination.texture.id) {
		stop(
			`copyTextureToTexture within GPUTexture ${source.texture.id} is not built on Vulkan`,
		);
	}
	const fromRecord = textureRecords.record(source.texture.id);
	const toRecord = textureRecords.record(destination.texture.id);
	refuseTurned(r, "copyTextureToTexture source", fromRecord);
	const from = r.textures[slotOf(fromRecord.id)];
	const to = r.textures[slotOf(toRecord.id)];
	copyFromTexture(r.tracker, from.native, source.mipLevel, from.rest);
	copyToTexture(r.tracker, to.native, destination.mipLevel, to.rest);
	try flush(r);
	const read = imagePart(fromRecord, source, size);
	const written = imagePart(toRecord, destination, size);
	return checked(vulkanCopyImage(
		from.native,
		read.mip,
		read.x,
		read.y,
		read.z,
		read.layer,
		to.native,
		written.mip,
		written.x,
		written.y,
		written.z,
		written.layer,
		from.info.aspect,
		read.layers,
		read.width,
		read.height,
		read.depth,
	));
}
