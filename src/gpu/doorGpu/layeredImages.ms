import { writeTexture } from "../../webgpu/device.ms";
import { GPUExtent3D, GPUTextureUsage } from "../../webgpu/types.ms";
import { writeQueue } from "./frame";
import { CUBE_FACES, makeTexture, noteArrayImage, noteCubeImage } from "./images";
import { PixelFormat, isDepthFormat, textureFormatOf } from "./pixelFormat";
import { layerBytes, texelBytes } from "./textureBytes";

export function cubeSize(size: int32): GPUExtent3D {
	return { width: size, height: size, depthOrArrayLayers: CUBE_FACES };
}

export function doorMakeCubeImage(rgba: Readonly<Span<uint32>>, size: int32): uint32 {
	const texels = (size as int64) * (size as int64) * (CUBE_FACES as int64);
	if (size <= 0 || rgba.length != texels) { return 0; }
	const texture = makeTexture({
		label: "makeCubeImage",
		size: cubeSize(size),
		format: "rgba8unorm",
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
	}, false);
	if (texture.id == 0) { return 0; }
	writeQueue().writeTexture(
		{ texture },
		rgba,
		{ offset: 0, bytesPerRow: size * 4, rowsPerImage: size },
		cubeSize(size),
	);
	noteCubeImage(texture.id);
	return texture.id;
}

// Layers of one size uploaded as a 2d-array image, sampled as texture_2d_array. `data` is every
// layer's rows, layer 0 first, tightly packed in `format`'s texels; 0 when it is not exactly that.
export function doorMakeArrayImage<T>(
	width: int32, height: int32, layers: int32, format: int32, data: Readonly<Span<T>>,
): uint32 {
	const pixelFormat = format as PixelFormat;
	if (width <= 0 || height <= 0 || layers < 1 || isDepthFormat(pixelFormat)) { return 0; }
	const textureFormat = textureFormatOf(pixelFormat);
	if ((data.length as int64) * (sizeof(T) as int64) != layerBytes(width, height, layers, textureFormat)) {
		return 0;
	}
	const size: GPUExtent3D = { width, height, depthOrArrayLayers: layers };
	const texture = makeTexture({
		label: "makeArrayImage",
		size,
		format: textureFormat,
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		textureBindingViewDimension: "2d-array",
	}, false);
	if (texture.id == 0) { return 0; }
	writeQueue().writeTexture(
		{ texture },
		data,
		{ offset: 0, bytesPerRow: width * (texelBytes(textureFormat) as int32), rowsPerImage: height },
		size,
	);
	noteArrayImage(texture.id);
	return texture.id;
}

// A width x height x depth volume uploaded as a 3d image, sampled as texture_3d; `data` is slice 0
// first, tightly packed. Only sampling is exposed: a 3d slice as a render attachment is refused by
// name on Vulkan (vulkan/pass.ms), so no volume target exists to differ per backend.
export function doorMakeVolumeImage<T>(
	width: int32, height: int32, depth: int32, format: int32, data: Readonly<Span<T>>,
): uint32 {
	const pixelFormat = format as PixelFormat;
	if (width <= 0 || height <= 0 || depth < 1 || isDepthFormat(pixelFormat)) { return 0; }
	const textureFormat = textureFormatOf(pixelFormat);
	if ((data.length as int64) * (sizeof(T) as int64) != layerBytes(width, height, depth, textureFormat)) {
		return 0;
	}
	const size: GPUExtent3D = { width, height, depthOrArrayLayers: depth };
	const texture = makeTexture({
		label: "makeVolumeImage",
		size,
		format: textureFormat,
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
		dimension: "3d",
	}, false);
	if (texture.id == 0) { return 0; }
	writeQueue().writeTexture(
		{ texture },
		data,
		{ offset: 0, bytesPerRow: width * (texelBytes(textureFormat) as int32), rowsPerImage: height },
		size,
	);
	return texture.id;
}
