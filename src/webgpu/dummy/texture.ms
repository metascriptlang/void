import {
	GPUExtent3D,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDescriptor,
	checkedTexelWritePitch,
} from "../types.ms";
import { TextureRecord, ViewRecord, slotIndex, textureRecords } from "../pool.ms";
import { formatInfo, viewDimensionOf } from "./conv";
import { has, stop, stopOnMember } from "./stop";

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	const info = formatInfo(descriptor.format, "GPUTextureDescriptor.format");
	const dimension: string | null = descriptor.dimension;
	if (dimension != null && dimension != "2d" && dimension != "3d") { stopOnMember("GPUTextureDescriptor.dimension", dimension); }
	const sampleCount = texture.sampleCount;
	if (sampleCount != 1 && sampleCount != 4) { stopOnMember("GPUTextureDescriptor.sampleCount", `${sampleCount}`); }
	if (has(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32) && (sampleCount != 1 || info.depth)) {
		stop("GPUTextureUsage.STORAGE_BINDING takes a single-sample colour texture");
	}
}

export function destroyTexture(texture: GPUTexture): void {}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	const index = textureRecords.slotIndex(destination.texture.id);
	const id = textureRecords.slots[index].id;
	if (!has(textureRecords.slots[index].usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(`writeTexture on GPUTexture ${id}, created without COPY_DST`);
	}
	if (textureRecords.slots[index].sampleCount != 1) { stop(`writeTexture on GPUTexture ${id}, which is multisampled`); }
	const volume = textureRecords.slots[index].volume;
	const mip = destination.mipLevel;
	const mips = textureRecords.slots[index].mipLevels;
	const layers = textureRecords.slots[index].layers;
	const depth = volume && mip >= 0 && mip < mips ? Math.max(1, layers >> mip) : layers;
	const info = formatInfo(textureRecords.slots[index].format, "texture format");
	checkedTexelWritePitch(
		textureRecords.slots[index].width,
		textureRecords.slots[index].height,
		mips,
		depth,
		info.blockBytes,
		info.blockSide,
		(data.length as int64) * (sizeof T as int64),
		destination,
		layout,
		size,
	);
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void { viewDimensionOf(view.dimension); }

export function destroyView(view: GPUTextureView): void {}
