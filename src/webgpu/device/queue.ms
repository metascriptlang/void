import * as backend from "./backend";
import {
	GPUBuffer,
	GPUCommandBuffer,
	GPUExtent3D,
	GPUQueue,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
} from "../types.ms";
import {
	advanceFrame,
	checkedWriteBuffer,
	checkedWriteTexture,
	forgetWrittenBytes,
	markBufferWritten,
} from "../validate.ms";
import { bufferRecords } from "../pool.ms";
import { useDevice } from "./deviceThread";

@inline export function writeBuffer<T>(
	this self: GPUQueue,
	buffer: GPUBuffer,
	bufferOffset: int64,
	data: Readonly<Span<T>>,
): void {
	useDevice("GPUQueue.writeBuffer");
	defer backend.endUse();
	if (data.length == 0) { return; }
	const bytes = (data.length as int64) * (sizeof T as int64);
	const index = bufferRecords.slotIndex(buffer.id);
	checkedWriteBuffer(index, bufferOffset, bytes);
	backend.writeBuffer(buffer, bufferOffset, data);
	markBufferWritten(index, bufferOffset, bytes);
}

// sokol's sg_update_buffer: `data` is all the buffer holds from here on, so a backend may write it
// to another copy however much the buffer held before.
@inline export function replaceBuffer<T>(
	this self: GPUQueue,
	buffer: GPUBuffer,
	data: Readonly<Span<T>>,
): void {
	if (data.length == 0) { return; }
	forgetWrittenBytes(bufferRecords.slotIndex(buffer.id));
	self.writeBuffer(buffer, 0, data);
}

@inline export function writeTexture<T>(
	this self: GPUQueue,
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	dataLayout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedWriteTexture(destination.texture.id, "writeTexture");
	backend.writeTexture(destination, data, dataLayout, size);
}

when (emcc && !voidDummy && !voidCpu) {
	import {
		voidExternalImageLive,
		voidExternalImageWidth,
		voidExternalImageHeight,
	} from "../externalImage.h";
	import { GPUExternalImage, stop } from "../types.ms";
	import { checkedExternalImageCopy } from "../validate.ms";

	export function copyExternalImageToTexture(
		this self: GPUQueue,
		source: GPUExternalImage,
		destination: GPUTexelCopyTextureInfo,
		copySize: GPUExtent3D,
	): void {
		useDevice("GPUQueue.copyExternalImageToTexture");
		defer backend.endUse();
		if (voidExternalImageLive(source.id) == 0) {
			stop(
				`copyExternalImageToTexture from external image ${source.id}, which is closed ` +
					"or was never made",
			);
		}
		checkedExternalImageCopy(
			source.id,
			voidExternalImageWidth(source.id),
			voidExternalImageHeight(source.id),
			destination,
			copySize,
		);
		checkedWriteTexture(destination.texture.id, "copyExternalImageToTexture");
		backend.copyExternalImageToTexture(source, destination, copySize);
	}
}

@inline export function submit(this self: GPUQueue, commandBuffer: GPUCommandBuffer): void {
	useDevice("GPUQueue.submit");
	defer backend.endUse();
	backend.submit(commandBuffer);
	advanceFrame();
}
