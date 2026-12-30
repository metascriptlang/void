import {
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyTextureInfo,
	checkedTexelBufferLayout,
	textureFormatFacts,
} from "../types.ms";
import { bufferRecords, slotIndex, textureRecords } from "../pool.ms";
import { buffers } from "../dummy/buffer";
import { copyBytes } from "../dummy/bytes.ms";
import { stop } from "../dummy/stop";
import { isScreen } from "./surface";
import { texelOffset, texelSlot, textures, touch } from "./texture";

when (voidSceneKit && !voidWatch) {
	import { voidSceneRead } from "../scenekit/scene.h";
}

export { copyBufferToBuffer } from "../dummy/copy";

struct BufferRows {
	slot: int32;
	offset: int64;
	rowPitch: int64;
	imagePitch: int64;
}

function bufferRows(
	member: string, copy: GPUTexelCopyBufferInfo, texel: int32, size: GPUExtent3D,
): BufferRows {
	const slot = bufferRecords.slotIndex(copy.buffer.id);
	const pitch =
		checkedTexelBufferLayout(member, texel, bufferRecords.slots[slot].size, copy, size) as int64;
	const rows = copy.rowsPerImage == 0 ? size.height : copy.rowsPerImage;
	return { slot, offset: copy.offset, rowPitch: pitch, imagePitch: pitch * (rows as int64) };
}

function at(rows: BufferRows, image: int32, y: int32): int64 {
	return rows.offset + (image as int64) * rows.imagePitch + (y as int64) * rows.rowPitch;
}

function rowOf(slot: int32, copy: GPUTexelCopyTextureInfo, image: int32, y: int32): int64 {
	const origin = copy.origin;
	return texelOffset(
		textureRecords.slots[slot], copy.mipLevel, origin.x, origin.y + y, origin.z + image,
	);
}

// A SceneKit build's screen has no texels until something reads it.
function readScene(texture: uint32, slot: int32): void {
	when (voidSceneKit) {
		if (!isScreen(texture)) { return; }
		when (voidWatch) {
			stop("a read of the screen, which SceneKit does not give back on a watch");
		} else {
			const record = textureRecords.slots[slot];
			if (record.format != "rgba8unorm") { stop(`a read of a screen that is ${record.format}`); }
			voidSceneRead(textures[slot].levels[0][0], record.width, record.height);
		}
	}
}

export function copyTextureToBuffer(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyBufferInfo,
	size: GPUExtent3D,
): void {
	const from = texelSlot("copyTextureToBuffer", source.texture.id);
	readScene(source.texture.id, from);
	const texel = textureFormatFacts(textureRecords.slots[from].format).blockBytes;
	const rows = bufferRows("copyTextureToBuffer destination", destination, texel, size);
	const rowBytes = (size.width as int64) * (texel as int64);
	for (let image = 0; image < size.depthOrArrayLayers; image++) {
		for (let y = 0; y < size.height; y++) {
			copyBytes(
				buffers[rows.slot].bytes, at(rows, image, y),
				textures[from].levels[source.mipLevel], rowOf(from, source, image, y), rowBytes,
			);
		}
	}
}

export function copyBufferToTexture(
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const to = texelSlot("copyBufferToTexture", destination.texture.id);
	const texel = textureFormatFacts(textureRecords.slots[to].format).blockBytes;
	const rows = bufferRows("copyBufferToTexture source", source, texel, size);
	const rowBytes = (size.width as int64) * (texel as int64);
	for (let image = 0; image < size.depthOrArrayLayers; image++) {
		for (let y = 0; y < size.height; y++) {
			touch(to);
			copyBytes(
				textures[to].levels[destination.mipLevel], rowOf(to, destination, image, y),
				buffers[rows.slot].bytes, at(rows, image, y), rowBytes,
			);
		}
	}
}

export function copyTextureToTexture(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const from = texelSlot("copyTextureToTexture source", source.texture.id);
	readScene(source.texture.id, from);
	const to = texelSlot("copyTextureToTexture destination", destination.texture.id);
	const rowBytes = (size.width as int64) *
		(textureFormatFacts(textureRecords.slots[from].format).blockBytes as int64);
	for (let image = 0; image < size.depthOrArrayLayers; image++) {
		for (let y = 0; y < size.height; y++) {
			touch(to);
			copyBytes(
				textures[to].levels[destination.mipLevel], rowOf(to, destination, image, y),
				textures[from].levels[source.mipLevel], rowOf(from, source, image, y), rowBytes,
			);
		}
	}
}
