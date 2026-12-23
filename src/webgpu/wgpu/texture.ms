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
	checkedTexelWritePitch,
	labelOf,
	labelText,
} from "../types.ms";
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
	WGPUFeatureName,
	WGPUTextureAspect,
	WGPUTextureDimension,
	WGPUTextureFormat,
	WGPUTextureViewDimension,
} from "./constants";
import { FormatInfo, formatInfo, hasFeature, viewDimensionOf } from "./conv";
import { has, stop, stopOnMember } from "./stop";
import {
	WgTextureImpl,
	WgViewImpl,
	wgCopyExternalImage,
	wgCreateTexture,
	wgCreateView,
	wgReleaseTexture,
	wgReleaseView,
	wgTextureNative,
	wgWriteTexture,
} from "./wgpu.h";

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

function storageCapable(native: WGPUTextureFormat): boolean {
	return match (native) {
		WGPUTextureFormat.BGRA8Unorm => hasFeature(WGPUFeatureName.BGRA8UnormStorage),
		WGPUTextureFormat.RGBA8Unorm | WGPUTextureFormat.RGBA8Uint | WGPUTextureFormat.RGBA8Sint => true,
		WGPUTextureFormat.RGBA16Uint | WGPUTextureFormat.RGBA16Float => true,
		WGPUTextureFormat.R32Uint | WGPUTextureFormat.R32Float => true,
		WGPUTextureFormat.RG32Float | WGPUTextureFormat.RGBA32Float => true,
		_ => false,
	};
}

export function storageFormatOf(format: GPUTextureFormat | null, member: string): WGPUTextureFormat {
	if (format == null) { stop(`${member} is required for a storage-texture binding`); }
	const name: string = format;
	const info = formatInfo(format, member);
	if (!storageCapable(info.native)) { stop(`${member} '${name}' is not a WebGPU storage texture format (bgra8unorm needs the device feature bgra8unorm-storage)`); }
	return info.native;
}

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	const info = formatInfo(descriptor.format, "GPUTextureDescriptor.format");
	if (has(descriptor.usage, GPUTextureUsage.STORAGE_BINDING as int32)) { storageFormatOf(descriptor.format, "GPUTextureDescriptor.format"); }
	const width = texture.width;
	const height = texture.height;
	const dimension: string | null = descriptor.dimension;
	if (dimension != null && dimension != "2d" && dimension != "3d") { stopOnMember("GPUTextureDescriptor.dimension", dimension); }
	const volume = texture.volume;
	const layers = texture.layers;
	const mipLevels = texture.mipLevels;
	const sampleCount = texture.sampleCount;
	if (sampleCount != 1 && sampleCount != 4) {
		stopOnMember("GPUTextureDescriptor.sampleCount", `${sampleCount}`);
	}
	// Not every browser knows the bit, and leaving it off changes only the memory the texture takes.
	const usage = texture.usage & ~(GPUTextureUsage.TRANSIENT_ATTACHMENT as int32);
	const attachment = has(usage, GPUTextureUsage.RENDER_ATTACHMENT as int32);
	if (sampleCount > 1 && has(usage, GPUTextureUsage.STORAGE_BINDING as int32)) { stop("a multisampled texture cannot be STORAGE_BINDING"); }
	if (attachment && info.native == WGPUTextureFormat.RG11B10Ufloat && !hasFeature(WGPUFeatureName.RG11B10UfloatRenderable)) {
		stop("rg11b10ufloat as RENDER_ATTACHMENT needs the device feature rg11b10ufloat-renderable, which this device was not created with");
	}
	const label = labelText(descriptor.label);
	const native = wgCreateTexture(
		width,
		height,
		layers,
		mipLevels,
		(volume ? WGPUTextureDimension.ThreeD : WGPUTextureDimension.TwoD) as int32,
		info.native as int32,
		usage,
		sampleCount,
		label,
	);
	if (native == null) { stop(`wgpuDeviceCreateTexture failed for ${labelOf(descriptor.label)}`); }
	put(textures, texture.id, { info: info, native: native });
}

export function destroyTexture(texture: GPUTexture): void {
	const index = textureRecords.slotIndex(texture.id);
	wgReleaseTexture(textures[index].native);
	vacate(textures, texture.id);
}

export function nativeTexture(texture: GPUTexture): Ptr<void> {
	return wgTextureNative(textures[textureRecords.slotIndex(texture.id)].native);
}

export function copyExternalImageToTexture(source: GPUExternalImage, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	const native = textures[textureRecords.slotIndex(destination.texture.id)].native;
	wgCopyExternalImage(source.id, native, destination.mipLevel, destination.origin.x, destination.origin.y, destination.origin.z, size.width, size.height);
}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	const index = textureRecords.slotIndex(destination.texture.id);
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (!has(textureRecords.slots[index].usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(`writeTexture on GPUTexture ${destination.texture.id}, created without COPY_DST`);
	}
	const info = textures[index].info;
	const mip = destination.mipLevel;
	const mips = textureRecords.slots[index].mipLevels;
	const depth = textureRecords.slots[index].volume && mip >= 0 && mip < mips ? Math.max(1, textureRecords.slots[index].layers >> mip) : textureRecords.slots[index].layers;
	const bytesPerRow = checkedTexelWritePitch(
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
	wgWriteTexture(
		textures[index].native,
		data[0],
		bytes,
		layout.offset,
		bytesPerRow,
		layout.rowsPerImage == 0 ? size.height / info.blockSide : layout.rowsPerImage,
		mip,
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
	const native = wgCreateView(textures[t].native, WGPUTextureAspect.All as int32, dimension as int32, baseMip, mipCount, baseLayer, layerCount, label);
	if (native == null) { stop(`wgpuTextureCreateView failed for ${labelOf(descriptor.label)}`); }
	let binding = NO_VIEW;
	if (has(textureRecords.slots[t].usage, GPUTextureUsage.TEXTURE_BINDING as int32)) {
		binding = native;
		if (info.stencil) {
			binding = wgCreateView(textures[t].native, WGPUTextureAspect.DepthOnly as int32, dimension as int32, baseMip, mipCount, baseLayer, layerCount, label);
		}
		if (binding == null) {
			stop(`wgpuTextureCreateView (depth aspect) failed for ${labelOf(descriptor.label)}`);
		}
	}
	put(views, view.id, { native: native, binding: binding, swapchainResolve: NO_VIEW, dimension: dimension });
}

export function destroyView(view: GPUTextureView): void {
	const index = viewRecords.slotIndex(view.id);
	if (views[index].binding != views[index].native) { wgReleaseView(views[index].binding); }
	wgReleaseView(views[index].native);
	vacate(views, view.id);
}
