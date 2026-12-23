import * as backend from "./backend";
import {
	GPUBuffer,
	GPUCommandBuffer,
	GPUCommandEncoder,
	GPUDevice,
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyTextureInfo,
} from "../types.ms";
import {
	checkedBufferToBuffer,
	checkedCopyBuffer,
	checkedCopyTexture,
	checkedCreateEncoder,
	checkedFinish,
	checkedMarker,
	checkedOutsidePass,
	checkedPopGroup,
	checkedPushGroup,
	checkedTextureToTexture,
	markBufferRead,
	markBufferUsed,
	markTextureRead,
} from "../validate.ms";
import { useDevice } from "./deviceThread";

@inline export function createCommandEncoder(this self: GPUDevice): GPUCommandEncoder {
	useDevice("GPUDevice.createCommandEncoder");
	defer backend.endUse();
	checkedCreateEncoder();
	return backend.createCommandEncoder();
}

@inline export function copyBufferToBuffer(
	this self: GPUCommandEncoder,
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("copyBufferToBuffer");
	checkedBufferToBuffer(source, sourceOffset, destination, destinationOffset, size);
	if (size == 0) { return; }
	markBufferRead(source.id);
	markBufferUsed(destination.id);
	backend.copyBufferToBuffer(source, sourceOffset, destination, destinationOffset, size);
}

@inline export function copyBufferToTexture(
	this self: GPUCommandEncoder,
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	copySize: GPUExtent3D,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("copyBufferToTexture");
	checkedCopyBuffer("copyBufferToTexture", source.buffer, true);
	checkedCopyTexture("copyBufferToTexture", destination, false, copySize);
	markBufferRead(source.buffer.id);
	backend.copyBufferToTexture(source, destination, copySize);
}

@inline export function copyTextureToBuffer(
	this self: GPUCommandEncoder,
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyBufferInfo,
	copySize: GPUExtent3D,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("copyTextureToBuffer");
	checkedCopyTexture("copyTextureToBuffer", source, true, copySize);
	checkedCopyBuffer("copyTextureToBuffer", destination.buffer, false);
	markTextureRead(source.texture.id);
	markBufferUsed(destination.buffer.id);
	backend.copyTextureToBuffer(source, destination, copySize);
}

@inline export function copyTextureToTexture(
	this self: GPUCommandEncoder,
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	copySize: GPUExtent3D,
): void {
	backend.beginUse();
	defer backend.endUse();
	checkedOutsidePass("copyTextureToTexture");
	checkedTextureToTexture(source, destination, copySize);
	markTextureRead(source.texture.id);
	backend.copyTextureToTexture(source, destination, copySize);
}

@inline export function pushDebugGroup(this self: GPUCommandEncoder, label: string): void {
	useDevice("GPUCommandEncoder.pushDebugGroup");
	defer backend.endUse();
	checkedPushGroup();
	backend.pushDebugGroup(label);
}
@inline export function popDebugGroup(this self: GPUCommandEncoder): void {
	useDevice("GPUCommandEncoder.popDebugGroup");
	defer backend.endUse();
	checkedPopGroup();
	backend.popDebugGroup();
}
@inline export function insertDebugMarker(this self: GPUCommandEncoder, label: string): void {
	useDevice("GPUCommandEncoder.insertDebugMarker");
	defer backend.endUse();
	checkedMarker();
	backend.insertDebugMarker(label);
}

@inline export function finish(this self: GPUCommandEncoder): GPUCommandBuffer {
	useDevice("GPUCommandEncoder.finish");
	defer backend.endUse();
	checkedFinish();
	return backend.finish(self);
}
