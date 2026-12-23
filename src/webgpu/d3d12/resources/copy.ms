import {
	dx12CopyBufferTexture,
	dx12CopyTexture,
	dx12MemoryWriteRows,
	dx12QueryResolve,
} from "../d3d12.h";
import { FormatInfo, copyableFormat, has } from "../conv.ms";
import { FrameRing, NativeError, checked, stop } from "../frame.ms";
import { alignUp } from "../memory.ms";
import {
	STATE_COPY_DEST,
	STATE_COPY_SOURCE,
	SubresourceRange,
	flushTransitions,
} from "../tracker.ms";
import {
	GPUBuffer,
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTextureUsage,
	checkedDepthTexelCopy,
	checkedTexelBufferLayout,
	checkedTexelWritePitch,
} from "../../types.ms";
import { TextureRecord, bufferRecords, slotOf, textureRecords } from "../../pool.ms";
import { copyRegion, useBuffer } from "./buffer.ms";
import { Resources, frameBase } from "./state.ms";
import {
	TEXTURE_DATA_PLACEMENT_ALIGNMENT,
	footprintOf,
	sliceOf,
	subresourceOf,
	useSubresources,
} from "./texture.ms";
import { upload } from "./upload.ms";

const TEXTURE_DATA_PITCH_ALIGNMENT: uint64 = 256;

export struct CopySplit {
	alignedOffset: uint64;
	bufferX: int32;
	bufferY: int32;
	textureX: int32;
	width: int32;
	bufferWidth: int32;
	bufferHeight: int32;
}

export function copyBufferToBuffer(
	ref r: Resources,
	ref ring: FrameRing,
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): Result<void, NativeError> {
	const from = bufferRecords.slotIndex(source.id);
	const target = bufferRecords.slotIndex(destination.id);
	useBuffer(r, source.id, from, STATE_COPY_SOURCE);
	useBuffer(r, destination.id, target, STATE_COPY_DEST);
	try copyRegion(r, ring, target, destinationOffset as uint64, r.buffers[from].native, r.buffers[from].frameBase(ring) + (sourceOffset as uint64), size as uint64);
	r.buffers[from].lastUse = ring.recording();
	return Result.ok(null);
}

export function resolveQueries(ref r: Resources, ref ring: FrameRing, heap: uint64, kind: int32, first: int32, count: int32, destination: GPUBuffer, destinationOffset: int64): Result<void, NativeError> {
	const target = bufferRecords.slotIndex(destination.id);
	useBuffer(r, destination.id, target, STATE_COPY_DEST);
	try checked(flushTransitions(r.tracker, ring.list));
	try checked(dx12QueryResolve(ring.list, heap, kind, first as uint32, count as uint32, r.buffers[target].native, destinationOffset as uint64));
	r.buffers[target].lastUse = ring.recording();
	return Result.ok(null);
}

function rangeOf(texture: TextureRecord, mipLevel: int32, z: int32, images: int32): SubresourceRange {
	return texture.volume
		? { baseMip: mipLevel, mips: 1, baseLayer: 0, layers: 1 }
		: { baseMip: mipLevel, mips: 1, baseLayer: z, layers: images };
}

function copiedTexel(ref r: Resources, member: string, texture: TextureRecord, writes: boolean, mipLevel: int32, size: GPUExtent3D): FormatInfo {
	const info = r.textures[slotOf(texture.id)].info;
	if (info.depth) {
		checkedDepthTexelCopy(member, texture.id, texture.format, info.stencil, writes, texture.width, texture.height, mipLevel, size);
	}
	return info;
}

export function writeTexture<T>(
	ref r: Resources,
	ref ring: FrameRing,
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): Result<void, NativeError> {
	const texture = textureRecords.record(destination.texture.id);
	if (!has(texture.usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(`writeTexture on GPUTexture ${texture.id}, created without COPY_DST`);
	}
	if (texture.sampleCount != 1) { stop(`writeTexture on GPUTexture ${texture.id}, which is multisampled`); }
	const mip = destination.mipLevel;
	const info = copiedTexel(r, "writeTexture", texture, true, mip, size);
	const depth = texture.volume && mip >= 0 && mip < texture.mipLevels ? Math.max(1, texture.layers >> mip) : texture.layers;
	const dataPitch = checkedTexelWritePitch(
		texture.width,
		texture.height,
		texture.mipLevels,
		depth,
		info.blockBytes,
		info.blockSide,
		(data.length as int64) * (sizeof T as int64),
		destination,
		layout,
		size,
	);
	const rowsPerImage = layout.rowsPerImage == 0 ? size.height / info.blockSide : layout.rowsPerImage;
	const index = slotOf(texture.id);
	const format = copyableFormat(info);
	const footprint = try footprintOf(r, format, size.width, size.height);
	useSubresources(r, texture, rangeOf(texture, mip, destination.origin.z, size.depthOrArrayLayers), STATE_COPY_DEST);
	try checked(flushTransitions(r.tracker, ring.list));
	for (let image: int32 = 0; image < size.depthOrArrayLayers; image++) {
		const staged = try upload(r, ring.slot(), footprint.bytes, TEXTURE_DATA_PLACEMENT_ALIGNMENT);
		const dataOffset = (layout.offset as uint64) + (dataPitch as uint64) * (rowsPerImage as uint64) * (image as uint64);
		try checked(dx12MemoryWriteRows(
			staged.pointer,
			data[0],
			dataOffset,
			dataPitch as uint64,
			footprint.rowBytes,
			footprint.rowPitch as uint64,
			footprint.rows,
		));
		const z = destination.origin.z + image;
		try checked(dx12CopyBufferTexture(
			ring.list,
			1,
			r.textures[index].native,
			subresourceOf(texture, mip, z),
			destination.origin.x as uint32,
			destination.origin.y as uint32,
			sliceOf(texture, z),
			staged.native,
			staged.offset,
			format,
			size.width as uint32,
			size.height as uint32,
			footprint.rowPitch,
			0,
			0,
			size.width as uint32,
			size.height as uint32,
		));
	}
	return Result.ok(null);
}

function alignDownForPlacement(offset: uint64): uint64 {
	return offset / TEXTURE_DATA_PLACEMENT_ALIGNMENT * TEXTURE_DATA_PLACEMENT_ALIGNMENT;
}

export function splitTextureCopy(
	offset: uint64,
	blockBytes: int32,
	bytesPerRow: int32,
	originX: int32,
	width: int32,
	height: int32,
): Vec<CopySplit> {
	const alignedOffset = alignDownForPlacement(offset);
	if (offset == alignedOffset) {
		return [{
			alignedOffset: alignedOffset,
			bufferX: 0,
			bufferY: 0,
			textureX: originX,
			width: width,
			bufferWidth: width,
			bufferHeight: height,
		}];
	}
	const texelsPerRow = bytesPerRow / blockBytes;
	const skipped = ((offset - alignedOffset) as int32) / blockBytes;
	const bufferX = skipped % texelsPerRow;
	const bufferY = skipped / texelsPerRow;
	if (width + bufferX <= texelsPerRow) {
		return [{
			alignedOffset: alignedOffset,
			bufferX: bufferX,
			bufferY: bufferY,
			textureX: originX,
			width: width,
			bufferWidth: width + bufferX,
			bufferHeight: height + bufferY,
		}];
	}
	const firstWidth = texelsPerRow - bufferX;
	const secondOffset = offset + ((firstWidth * blockBytes) as uint64);
	const secondAligned = alignDownForPlacement(secondOffset);
	const secondSkipped = ((secondOffset - secondAligned) as int32) / blockBytes;
	const secondX = secondSkipped % texelsPerRow;
	const secondY = secondSkipped / texelsPerRow;
	return [
		{
			alignedOffset: alignedOffset,
			bufferX: bufferX,
			bufferY: bufferY,
			textureX: originX,
			width: firstWidth,
			bufferWidth: texelsPerRow,
			bufferHeight: height + bufferY,
		},
		{
			alignedOffset: secondAligned,
			bufferX: secondX,
			bufferY: secondY,
			textureX: originX + firstWidth,
			width: width - firstWidth,
			bufferWidth: width - firstWidth + secondX,
			bufferHeight: height + secondY,
		},
	];
}

function copyBufferTexture(
	ref r: Resources,
	ref ring: FrameRing,
	toTexture: boolean,
	buffer: uint64,
	offset: int64,
	bytesPerRow: int32,
	rowsPerImage: int32,
	texture: TextureRecord,
	info: FormatInfo,
	copy: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): Result<void, NativeError> {
	const index = slotOf(texture.id);
	const rowPitch = alignUp(bytesPerRow as uint64, TEXTURE_DATA_PITCH_ALIGNMENT);
	const imageBytes = (bytesPerRow as uint64) * (rowsPerImage as uint64);
	try checked(flushTransitions(r.tracker, ring.list));
	for (let image: int32 = 0; image < size.depthOrArrayLayers; image++) {
		const z = copy.origin.z + image;
		const splits = splitTextureCopy(
			(offset as uint64) + imageBytes * (image as uint64),
			info.blockBytes,
			rowPitch as int32,
			copy.origin.x,
			size.width,
			size.height,
		);
		for (const split of splits) {
			try checked(dx12CopyBufferTexture(
				ring.list,
				toTexture ? 1 : 0,
				r.textures[index].native,
				subresourceOf(texture, copy.mipLevel, z),
				split.textureX as uint32,
				copy.origin.y as uint32,
				sliceOf(texture, z),
				buffer,
				split.alignedOffset,
				copyableFormat(info),
				split.bufferWidth as uint32,
				split.bufferHeight as uint32,
				rowPitch as uint32,
				split.bufferX as uint32,
				split.bufferY as uint32,
				split.width as uint32,
				size.height as uint32,
			));
		}
	}
	return Result.ok(null);
}

export function copyBufferToTexture(
	ref r: Resources,
	ref ring: FrameRing,
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): Result<void, NativeError> {
	const from = bufferRecords.slotIndex(source.buffer.id);
	const texture = textureRecords.record(destination.texture.id);
	const info = copiedTexel(r, "copyBufferToTexture destination", texture, true, destination.mipLevel, size);
	const bytesPerRow = checkedTexelBufferLayout("copyBufferToTexture source", info.blockBytes, bufferRecords.slots[from].size, source, size);
	const rowsPerImage = source.rowsPerImage == 0 ? size.height : source.rowsPerImage;
	useBuffer(r, source.buffer.id, from, STATE_COPY_SOURCE);
	useSubresources(r, texture, rangeOf(texture, destination.mipLevel, destination.origin.z, size.depthOrArrayLayers), STATE_COPY_DEST);
	const native = r.buffers[from].native;
	try copyBufferTexture(r, ring, true, native, (r.buffers[from].frameBase(ring) as int64) + source.offset, bytesPerRow, rowsPerImage, texture, info, destination, size);
	r.buffers[from].lastUse = ring.recording();
	return Result.ok(null);
}

export function copyTextureToBuffer(
	ref r: Resources,
	ref ring: FrameRing,
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyBufferInfo,
	size: GPUExtent3D,
): Result<void, NativeError> {
	const texture = textureRecords.record(source.texture.id);
	const target = bufferRecords.slotIndex(destination.buffer.id);
	const info = copiedTexel(r, "copyTextureToBuffer source", texture, false, source.mipLevel, size);
	const bytesPerRow = checkedTexelBufferLayout(
		"copyTextureToBuffer destination",
		info.blockBytes,
		bufferRecords.slots[target].size,
		destination,
		size,
	);
	const rowsPerImage = destination.rowsPerImage == 0 ? size.height : destination.rowsPerImage;
	useSubresources(r, texture, rangeOf(texture, source.mipLevel, source.origin.z, size.depthOrArrayLayers), STATE_COPY_SOURCE);
	useBuffer(r, destination.buffer.id, target, STATE_COPY_DEST);
	const native = r.buffers[target].native;
	try copyBufferTexture(r, ring, false, native, destination.offset, bytesPerRow, rowsPerImage, texture, info, source, size);
	r.buffers[target].lastUse = ring.recording();
	return Result.ok(null);
}

export function copyTextureToTexture(
	ref r: Resources,
	ref ring: FrameRing,
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): Result<void, NativeError> {
	const fromRecord = textureRecords.record(source.texture.id);
	const toRecord = textureRecords.record(destination.texture.id);
	const from = slotOf(fromRecord.id);
	const to = slotOf(toRecord.id);
	const images = fromRecord.volume ? 1 : size.depthOrArrayLayers;
	const read = rangeOf(fromRecord, source.mipLevel, source.origin.z, images);
	const written = rangeOf(toRecord, destination.mipLevel, destination.origin.z, images);
	if (
		from == to && read.baseMip == written.baseMip
			&& read.baseLayer < written.baseLayer + written.layers && written.baseLayer < read.baseLayer + read.layers
	) {
		stop(`copyTextureToTexture reads and writes one subresource of mip ${source.mipLevel} of GPUTexture ${source.texture.id}, which d3d12 holds in one state`);
	}
	useSubresources(r, fromRecord, read, STATE_COPY_SOURCE);
	useSubresources(r, toRecord, written, STATE_COPY_DEST);
	try checked(flushTransitions(r.tracker, ring.list));
	const depth = fromRecord.volume ? size.depthOrArrayLayers : 1;
	for (let image: int32 = 0; image < images; image++) {
		try checked(dx12CopyTexture(
			ring.list,
			r.textures[to].native,
			subresourceOf(toRecord, destination.mipLevel, destination.origin.z + image),
			destination.origin.x as uint32,
			destination.origin.y as uint32,
			sliceOf(toRecord, destination.origin.z),
			r.textures[from].native,
			subresourceOf(fromRecord, source.mipLevel, source.origin.z + image),
			source.origin.x as uint32,
			source.origin.y as uint32,
			sliceOf(fromRecord, source.origin.z),
			size.width as uint32,
			size.height as uint32,
			depth as uint32,
		));
	}
	return Result.ok(null);
}
