import {
	GPUExtent3D,
	GPUExternalImage,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTextureUsage,
	checkedTexelWritePitch,
	sizeInsideMip,
} from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { slotIndex, textureRecords } from "../pool.ms";
import { cacheBindTextureSampler, cacheRestoreUnit0, cacheStoreUnit0, cacheUnpack } from "./cache";
import { GL_TEXTURE_CUBE_MAP } from "./constants";
import { FormatInfo } from "./conv";
import { deferGlErrorCheck } from "./errors";
import { stop } from "./stop";
import { imageTarget, rotateOnWholeWrite, textureName, textures } from "./texture";
import { oglCompressedTexSubImage, oglTexSubImage } from "./glCalls";

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	const index = textureRecords.slotIndex(destination.texture.id);
	const bytes = (data.length as int64) * (sizeof T as int64);
	if (!hasFlag(textureRecords.slots[index].usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(
			`writeTexture on GPUTexture ${textureRecords.slots[index].id}, created without ` +
				"COPY_DST",
		);
	}
	const info = textures[index].info;
	const mip = destination.mipLevel;
	const mips = textureRecords.slots[index].mipLevels;
	const volume = textureRecords.slots[index].volume;
	const depth = volume && mip >= 0 && mip < mips
		? Math.max(1, textureRecords.slots[index].layers >> mip)
		: textureRecords.slots[index].layers;
	const rowPitch = checkedTexelWritePitch(
		textureRecords.slots[index].width,
		textureRecords.slots[index].height,
		mips,
		depth,
		info.blockBytes,
		info.blockSide,
		bytes,
		destination,
		layout,
		size,
	);
	rotateOnWholeWrite(index, size);
	const rowsPerImage = layout.rowsPerImage == 0 ? size.height : layout.rowsPerImage;
	const target = textures[index].target;
	cacheStoreUnit0();
	cacheBindTextureSampler(0, target, textureName(index), 0);
	if (info.blockSide != 1) {
		writeBlocks(index, info, destination, data, layout, size, rowPitch);
		cacheRestoreUnit0();
		return;
	}
	cacheUnpack(target, rowPitch / info.blockBytes, rowsPerImage);
	const cube = target == GL_TEXTURE_CUBE_MAP;
	const first = destination.origin.z;
	const count = size.depthOrArrayLayers;
	const imageBytes = (rowPitch as int64) * (rowsPerImage as int64);
	for (let call = 0; call < (cube ? count : 1); call++) {
		oglTexSubImage(
			imageTarget(target, first + call),
			mip,
			destination.origin.x,
			destination.origin.y,
			cube ? 0 : first,
			size.width,
			size.height,
			cube ? 1 : count,
			info.pixelFormat,
			info.pixelType,
			data[0],
			layout.offset + imageBytes * (call as int64),
		);
	}
	cacheRestoreUnit0();
}

// GL reads compressed blocks tightly packed: the row length and image height are not for them.
function writeBlocks<T>(
	index: int32,
	info: FormatInfo,
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
	rowPitch: int32,
): void {
	const rowBytes = size.width / info.blockSide * info.blockBytes;
	const rows = size.height / info.blockSide;
	const images = size.depthOrArrayLayers;
	if (rowPitch != rowBytes || (images > 1 && layout.rowsPerImage != rows)) {
		stop(
			`writeTexture on GPUTexture ${textureRecords.slots[index].id}, a compressed one: gl ` +
				`takes its blocks tightly packed, ${rowBytes} bytes a row and ${rows} rows an ` +
				"image",
		);
	}
	const inside = sizeInsideMip(
		size,
		textureRecords.slots[index].width,
		textureRecords.slots[index].height,
		destination,
	);
	const imageBytes = rowBytes * rows;
	for (let z = 0; z < images; z++) {
		const layer = destination.origin.z + z;
		oglCompressedTexSubImage(
			imageTarget(textures[index].target, layer),
			destination.mipLevel,
			destination.origin.x,
			destination.origin.y,
			layer,
			inside.width,
			inside.height,
			info.internalFormat,
			data[0],
			layout.offset + (imageBytes as int64) * (z as int64),
			imageBytes,
		);
	}
	deferGlErrorCheck("writeTexture", null);
}

when (emcc) {
	import { voidExternalImageCopyGl } from "../externalImage.h";

	export function copyExternalImageToTexture(
		source: GPUExternalImage,
		destination: GPUTexelCopyTextureInfo,
		size: GPUExtent3D,
	): void {
		const index = textureRecords.slotIndex(destination.texture.id);
		const info = textures[index].info;
		rotateOnWholeWrite(index, size);
		const target = textures[index].target;
		cacheStoreUnit0();
		cacheBindTextureSampler(0, target, textureName(index), 0);
		cacheUnpack(target, size.width, size.height);
		voidExternalImageCopyGl(
			source.id,
			target,
			destination.mipLevel,
			destination.origin.x,
			destination.origin.y,
			destination.origin.z,
			size.width,
			size.height,
			info.pixelFormat,
			info.pixelType,
		);
		deferGlErrorCheck("copyExternalImageToTexture", null);
	}
}
