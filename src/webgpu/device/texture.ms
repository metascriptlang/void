import * as backend from "./backend";
import {
	GPUDevice,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureFormat,
	GPUTextureView,
	GPUTextureViewDescriptor,
	stop,
} from "../types.ms";
import {
	cachedLimits,
	checkedTexture,
	checkedViewRange,
	textureReadThisFrame,
	textureRecordOf,
} from "../validate.ms";
import {
	alive,
	allocate,
	free,
	slotIndex,
	slotOf,
	store,
	textureRecords,
	viewRecords,
} from "../pool.ms";
import { onDeviceThread, useDevice } from "./deviceThread";

@inline export function createTexture(
	this self: GPUDevice,
	descriptor: GPUTextureDescriptor,
): GPUTexture {
	useDevice("GPUDevice.createTexture");
	defer backend.endUse();
	checkedTexture(descriptor, cachedLimits());
	const id = allocate(textureRecords);
	store(textureRecords, textureRecordOf(id, descriptor));
	backend.createTexture(textureRecords.slots[slotOf(id)], descriptor);
	return { id: id };
}

export function createView(
	this self: GPUTexture,
	descriptor: GPUTextureViewDescriptor,
): GPUTextureView {
	useDevice("GPUTexture.createView");
	defer backend.endUse();
	const t = textureRecords.slotIndex(self.id);
	if (textureRecords.slots[t].swapchainView != 0) {
		return { id: textureRecords.slots[t].swapchainView };
	}
	const range = checkedViewRange(
		descriptor,
		self.id,
		textureRecords.slots[t].mipLevels,
		textureRecords.slots[t].layers,
		textureRecords.slots[t].volume,
		textureRecords.slots[t].cube,
	);
	const id = allocate(viewRecords);
	store(viewRecords, {
		id: id,
		texture: self.id,
		dimension: range.dimension,
		baseMip: range.baseMip,
		mipCount: range.mipCount,
		baseLayer: range.baseLayer,
		layerCount: range.layerCount,
		attachable: range.mipCount == 1 && range.layerCount == 1,
		swapchain: false,
	});
	backend.createView(viewRecords.slots[slotOf(id)], descriptor);
	return { id: id };
}

@inline export function destroy(this self: GPUTexture): void {
	useDevice("GPUTexture.destroy");
	defer backend.endUse();
	if (textureRecords.slots[textureRecords.slotIndex(self.id)].swapchainView != 0) {
		stop("the swapchain texture belongs to the platform");
	}
	backend.destroyTexture(self);
	free(textureRecords, self.id);
}
@inline export function destroy(this self: GPUTextureView): void {
	useDevice("GPUTextureView.destroy");
	defer backend.endUse();
	if (viewRecords.slots[viewRecords.slotIndex(self.id)].swapchain) { return; }
	backend.destroyView(self);
	free(viewRecords, self.id);
}

@inline export function width(this self: GPUTexture): int32 {
	onDeviceThread("GPUTexture.width");
	return textureRecords.slots[textureRecords.slotIndex(self.id)].width;
}
@inline export function height(this self: GPUTexture): int32 {
	onDeviceThread("GPUTexture.height");
	return textureRecords.slots[textureRecords.slotIndex(self.id)].height;
}
@inline export function usage(this self: GPUTexture): int32 {
	onDeviceThread("GPUTexture.usage");
	return textureRecords.slots[textureRecords.slotIndex(self.id)].usage;
}
@inline export function format(this self: GPUTexture): GPUTextureFormat {
	onDeviceThread("GPUTexture.format");
	return textureRecords.slots[textureRecords.slotIndex(self.id)].format;
}
@inline export function texture(this self: GPUTextureView): GPUTexture {
	onDeviceThread("GPUTextureView.texture");
	return { id: viewRecords.slots[viewRecords.slotIndex(self.id)].texture };
}
@inline export function baseMipLevel(this self: GPUTextureView): int32 {
	onDeviceThread("GPUTextureView.baseMipLevel");
	return viewRecords.slots[viewRecords.slotIndex(self.id)].baseMip;
}

@inline export function isAlive(this self: GPUTexture): boolean {
	onDeviceThread("GPUTexture.isAlive");
	return textureRecords.alive(self.id);
}
@inline export function readThisFrame(this self: GPUTexture): boolean {
	onDeviceThread("GPUTexture.readThisFrame");
	return textureReadThisFrame(self.id);
}
@inline export function isAlive(this self: GPUTextureView): boolean {
	onDeviceThread("GPUTextureView.isAlive");
	return viewRecords.alive(self.id);
}
