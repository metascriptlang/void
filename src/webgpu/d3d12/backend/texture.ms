import { TextureRecord, ViewRecord, slotOf } from "../../pool.ms";
import {
	GPUExtent3D,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDescriptor,
} from "../../types.ms";
import { renderPassOpen } from "../../validate.ms";
import { has } from "../conv.ms";
import * as descriptor from "../descriptor.ms";
import { NativeError } from "../frame.ms";
import * as resources from "../resources.ms";
import { descriptors, natives, opened, ran, ring, setLabel } from "./device.ms";
import { invalidateBindings } from "./passState.ms";

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	opened("createTexture");
	ran("createTexture", resources.createTexture(natives, ring, texture));
	const slot = slotOf(texture.id);
	setLabel(natives.textures[slot].native, descriptor.label);
	if (
		has(texture.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32) &&
		!texture.volume &&
		texture.layers == 1 &&
		texture.mipLevels == 1
	) {
		ran("createTexture", attachTexture(slot, texture.sampleCount > 1));
	}
}

function attachTexture(slot: int32, multisampled: boolean): Result<void, NativeError> {
	natives.textures[slot].target = try descriptor.makeAttachment(
		descriptors,
		natives.textures[slot].native,
		natives.textures[slot].info,
		multisampled,
	);
	return Result.ok(null);
}

export function untarget(native: resources.TextureNative): void {
	if (native.target != resources.NO_TARGET) {
		descriptor.freeAttachment(descriptors, native.info.depth, native.target);
	}
}

export function nativeTexture(texture: GPUTexture): uint64 {
	return natives.textures[slotOf(texture.id)].native;
}

export function destroyTexture(texture: GPUTexture): void {
	untarget(natives.textures[slotOf(texture.id)]);
	resources.destroyTexture(natives, ring, texture.id);
}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	ran("writeTexture", resources.writeTexture(natives, ring, destination, data, layout, size));
	if (renderPassOpen()) { invalidateBindings(); }
}

export function createView(view: ViewRecord, viewDescriptor: GPUTextureViewDescriptor): void {
	opened("createView");
	ran("createView", descriptor.createView(descriptors, natives, view));
}

export function destroyView(view: GPUTextureView): void {
	descriptor.destroyView(descriptors, ring, view.id);
}

export function viewDescriptor(view: GPUTextureView): uint64 {
	return descriptors.viewHandle(view.id);
}
