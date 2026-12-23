import {
	GPUExtent3D,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDescriptor,
} from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { checkedTextureWrite } from "../validate/copy.ms";
import { TextureRecord, ViewRecord, record, textureRecords } from "../pool.ms";
import { formatInfo, viewDimensionOf } from "./conv";
import { stop, stopOnMember } from "./stop";

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	const info = formatInfo(descriptor.format, "GPUTextureDescriptor.format");
	const dimension: string | null = descriptor.dimension;
	if (dimension != null && dimension != "2d" && dimension != "3d") {
		stopOnMember("GPUTextureDescriptor.dimension", dimension);
	}
	const sampleCount = texture.sampleCount;
	if (sampleCount != 1 && sampleCount != 4) {
		stopOnMember("GPUTextureDescriptor.sampleCount", `${sampleCount}`);
	}
	const storage = hasFlag(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32);
	if (storage && (sampleCount != 1 || info.depth)) {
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
	const texture = textureRecords.record(destination.texture.id);
	if (texture.sampleCount != 1) {
		stop(`writeTexture on GPUTexture ${texture.id}, which is multisampled`);
	}
	const info = formatInfo(texture.format, "texture format");
	const bytes = (data.length as int64) * (sizeof T as int64);
	checkedTextureWrite(destination, bytes, layout, size, info.blockBytes, info.blockSide);
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void {
	viewDimensionOf(view.dimension);
}

export function destroyView(view: GPUTextureView): void {}
