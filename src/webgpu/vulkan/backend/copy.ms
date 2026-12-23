import * as resources from "../resources";
import {
	GPUBuffer,
	GPUExtent3D,
	GPUTexelCopyBufferInfo,
	GPUTexelCopyTextureInfo,
} from "../../types.ms";
import { natives, ran } from "./device";

export function copyBufferToBuffer(
	source: GPUBuffer,
	sourceOffset: int64,
	destination: GPUBuffer,
	destinationOffset: int64,
	size: int64,
): void {
	ran(
		"copyBufferToBuffer",
		resources.copyBufferToBuffer(
			natives,
			source,
			sourceOffset,
			destination,
			destinationOffset,
			size,
		),
	);
}

export function copyBufferToTexture(
	source: GPUTexelCopyBufferInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	ran("copyBufferToTexture", resources.copyBufferToTexture(natives, source, destination, size));
}

export function copyTextureToBuffer(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyBufferInfo,
	size: GPUExtent3D,
): void {
	ran("copyTextureToBuffer", resources.copyTextureToBuffer(natives, source, destination, size));
}

export function copyTextureToTexture(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	ran("copyTextureToTexture", resources.copyTextureToTexture(natives, source, destination, size));
}
