import {
	GPUExtent3D,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDescriptor,
	textureFormatFacts,
} from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { checkedTextureWrite } from "../validate/copy.ms";
import { TextureRecord, ViewRecord, textureRecords } from "../pool.ms";
import { stop, stopOnMember } from "./stop";

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	const info = textureFormatFacts(descriptor.format);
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
	const info = textureFormatFacts(texture.format);
	const bytes = (data.length as int64) * (sizeof T as int64);
	checkedTextureWrite(destination, bytes, layout, size, info.blockBytes, info.blockSide);
}

export function createView(_view: ViewRecord, _descriptor: GPUTextureViewDescriptor): void {}

export function destroyView(view: GPUTextureView): void {}
