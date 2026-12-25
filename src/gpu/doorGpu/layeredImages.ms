import { GPUExtent3D, GPUTextureUsage } from "../../webgpu/types.ms";
import { CUBE_FACES, makeImageOf, noteArrayImage, noteCubeImage } from "./images";
import { PixelFormat, isDepthFormat, textureFormatOf } from "./pixelFormat";
import { layerBytes } from "./textureBytes";
import { ImageId, NO_IMAGE } from "../handles";

export function cubeSize(size: int32): GPUExtent3D {
	return { width: size, height: size, depthOrArrayLayers: CUBE_FACES };
}

export function doorMakeCubeImage(rgba: Readonly<Span<uint32>>, size: int32): ImageId {
	const texels = (size as int64) * (size as int64) * (CUBE_FACES as int64);
	if (size <= 0 || rgba.length != texels) { return NO_IMAGE; }
	const image = makeImageOf({
		label: "makeCubeImage",
		size: cubeSize(size),
		format: "rgba8unorm",
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
	}, rgba);
	if (image != NO_IMAGE) { noteCubeImage(image); }
	return image;
}

// Layers of one size uploaded as a 2d-array image, sampled as texture_2d_array. `data` is every
// layer's rows, layer 0 first, tightly packed in `format`'s texels; 0 when it is not exactly that.
export function doorMakeArrayImage<T>(
	width: int32, height: int32, layers: int32, format: int32, data: Readonly<Span<T>>,
): ImageId {
	const pixelFormat = format as PixelFormat;
	if (width <= 0 || height <= 0 || layers < 1 || isDepthFormat(pixelFormat)) { return NO_IMAGE; }
	const textureFormat = textureFormatOf(pixelFormat);
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (bytes != layerBytes(width, height, layers, textureFormat)) { return NO_IMAGE; }
	const image = makeImageOf({
		label: "makeArrayImage",
		size: { width, height, depthOrArrayLayers: layers },
		format: textureFormat,
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		textureBindingViewDimension: "2d-array",
	}, data);
	if (image != NO_IMAGE) { noteArrayImage(image); }
	return image;
}

// A width x height x depth volume uploaded as a 3d image, sampled as texture_3d; `data` is slice 0
// first, tightly packed. Only sampling is exposed: a 3d slice as a render attachment is refused by
// name on Vulkan (vulkan/pass.ms), so no volume target exists to differ per backend.
export function doorMakeVolumeImage<T>(
	width: int32, height: int32, depth: int32, format: int32, data: Readonly<Span<T>>,
): ImageId {
	const pixelFormat = format as PixelFormat;
	if (width <= 0 || height <= 0 || depth < 1 || isDepthFormat(pixelFormat)) { return NO_IMAGE; }
	const textureFormat = textureFormatOf(pixelFormat);
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (bytes != layerBytes(width, height, depth, textureFormat)) { return NO_IMAGE; }
	return makeImageOf({
		label: "makeVolumeImage",
		size: { width, height, depthOrArrayLayers: depth },
		format: textureFormat,
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		dimension: "3d",
	}, data);
}
