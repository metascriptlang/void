import {
	GPUExtent3D,
	GPUExternalImage,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDescriptor,
	labelOf,
	labelText,
	refuse,
} from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { cachedFeatures } from "../validate.ms";
import { checkedTextureWrite } from "../validate/copy.ms";
import { storageFormatRefusal, textureUsageRefusal } from "../validate/webgpuRules.ms";
import {
	TextureRecord,
	ViewRecord,
	put,
	slotIndex,
	textureRecords,
	vacate,
	viewRecords,
} from "../pool.ms";
import {
	WGPUTextureAspect,
	WGPUTextureDimension,
	WGPUTextureFormat,
	WGPUTextureViewDimension,
} from "./constants";
import { FormatInfo, formatInfo, viewDimensionOf } from "./conv";
import { destroyTextureAfterSubmit } from "./queue";
import { stop, stopOnMember } from "./stop";
import {
	WgTextureImpl,
	WgViewImpl,
	wgCopyExternalImage,
	wgCreateTexture,
	wgCreateView,
	wgReleaseView,
	wgTextureNative,
	wgWriteTexture,
} from "./wgpu.h";

@include("webgpu/webgpu.h");
extern const WGPUTextureDimension_3D: WGPUTextureDimension;
extern const WGPUTextureDimension_2D: WGPUTextureDimension;
extern const WGPUTextureAspect_All: WGPUTextureAspect;
extern const WGPUTextureAspect_DepthOnly: WGPUTextureAspect;

export const NO_TEXTURE = null as unknown as Ptr<WgTextureImpl>;
export const NO_VIEW = null as unknown as Ptr<WgViewImpl>;

struct TextureSlot {
	info: FormatInfo;
	native: Ptr<WgTextureImpl>;
}

struct ViewSlot {
	native: Ptr<WgViewImpl>;
	binding: Ptr<WgViewImpl>;
	swapchainResolve: Ptr<WgViewImpl>;
	dimension: WGPUTextureViewDimension;
}

export let textures: Vec<TextureSlot> = [{}];
export let views: Vec<ViewSlot> = [{}];

export function storageFormatOf(
	format: GPUTextureFormat | null,
	member: string,
): WGPUTextureFormat {
	if (format == null) { stop(`${member} is required for a storage-texture binding`); }
	const info = formatInfo(format);
	refuse(storageFormatRefusal(format, member, cachedFeatures()));
	return info.native;
}

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	const info = formatInfo(descriptor.format);
	if (hasFlag(descriptor.usage, GPUTextureUsage.STORAGE_BINDING as int32)) {
		storageFormatOf(descriptor.format, "GPUTextureDescriptor.format");
	}
	const sampleCount = texture.sampleCount;
	if (sampleCount != 1 && sampleCount != 4) {
		stopOnMember("GPUTextureDescriptor.sampleCount", `${sampleCount}`);
	}
	refuse(textureUsageRefusal(texture, cachedFeatures()));
	// Not every browser knows the bit, and leaving it off changes only the memory the texture
	// takes.
	const usage = texture.usage & ~(GPUTextureUsage.TRANSIENT_ATTACHMENT as int32);
	const native = wgCreateTexture(
		texture.width,
		texture.height,
		texture.layers,
		texture.mipLevels,
		(texture.volume ? WGPUTextureDimension_3D : WGPUTextureDimension_2D) as int32,
		info.native as int32,
		usage,
		sampleCount,
		labelText(descriptor.label),
	);
	if (native == null) { stop(`wgpuDeviceCreateTexture failed for ${labelOf(descriptor.label)}`); }
	put(textures, texture.id, { info: info, native: native });
}

export function destroyTexture(texture: GPUTexture): void {
	destroyTextureAfterSubmit(textures[textureRecords.slotIndex(texture.id)].native);
	vacate(textures, texture.id);
}

export function nativeTexture(texture: GPUTexture): Ptr<void> {
	return wgTextureNative(textures[textureRecords.slotIndex(texture.id)].native);
}

export function copyExternalImageToTexture(
	source: GPUExternalImage,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const native = textures[textureRecords.slotIndex(destination.texture.id)].native;
	wgCopyExternalImage(
		source.id,
		native,
		destination.mipLevel,
		destination.origin.x,
		destination.origin.y,
		destination.origin.z,
		size.width,
		size.height,
	);
}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	const index = textureRecords.slotIndex(destination.texture.id);
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	const info = textures[index].info;
	const bytesPerRow = checkedTextureWrite(
		destination,
		bytes,
		layout,
		size,
		info.blockBytes,
		info.blockSide,
	);
	wgWriteTexture(
		textures[index].native,
		data[0],
		bytes,
		layout.offset,
		bytesPerRow,
		layout.rowsPerImage == 0 ? size.height / info.blockSide : layout.rowsPerImage,
		destination.mipLevel,
		destination.origin.x,
		destination.origin.y,
		destination.origin.z,
		size.width,
		size.height,
		size.depthOrArrayLayers,
	);
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void {
	const t = textureRecords.slotIndex(view.texture);
	const info = textures[t].info;
	const label = labelText(descriptor.label);
	const baseMip = view.baseMip;
	const mipCount = view.mipCount;
	const baseLayer = view.baseLayer;
	const layerCount = view.layerCount;
	const dimension = viewDimensionOf(view.dimension);
	const native = wgCreateView(
		textures[t].native,
		WGPUTextureAspect_All as int32,
		dimension as int32,
		baseMip,
		mipCount,
		baseLayer,
		layerCount,
		label,
	);
	if (native == null) { stop(`wgpuTextureCreateView failed for ${labelOf(descriptor.label)}`); }
	let binding = NO_VIEW;
	if (hasFlag(textureRecords.slots[t].usage, GPUTextureUsage.TEXTURE_BINDING as int32)) {
		binding = native;
		if (info.stencil) {
			binding = wgCreateView(
				textures[t].native,
				WGPUTextureAspect_DepthOnly as int32,
				dimension as int32,
				baseMip,
				mipCount,
				baseLayer,
				layerCount,
				label,
			);
		}
		if (binding == null) {
			stop(`wgpuTextureCreateView (depth aspect) failed for ${labelOf(descriptor.label)}`);
		}
	}
	put(views, view.id, {
		native: native,
		binding: binding,
		swapchainResolve: NO_VIEW,
		dimension: dimension,
	});
}

export function destroyView(view: GPUTextureView): void {
	const index = viewRecords.slotIndex(view.id);
	if (views[index].binding != views[index].native) { wgReleaseView(views[index].binding); }
	wgReleaseView(views[index].native);
	vacate(views, view.id);
}
