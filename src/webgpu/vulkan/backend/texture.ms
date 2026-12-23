import * as resources from "../resources";
import {
	GPUExtent3D,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureView,
	GPUTextureViewDescriptor,
} from "../../types.ms";
import { TextureRecord, ViewRecord } from "../../pool.ms";
import { natives, ran } from "./device";

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	ran("createTexture", resources.createTexture(natives, texture, descriptor));
}

export function destroyTexture(texture: GPUTexture): void {
	resources.destroyTexture(natives, texture.id);
}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	ran("writeTexture", resources.writeTexture(natives, destination, data, layout, size));
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void {
	ran("createView", resources.createView(natives, view, descriptor));
}

export function destroyView(view: GPUTextureView): void {
	resources.destroyView(natives, view.id);
}
