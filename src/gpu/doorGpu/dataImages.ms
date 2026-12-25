import { writeTexture } from "../../webgpu/device.ms";
import { GPUTextureUsage } from "../../webgpu/types.ms";
import { writeQueue } from "./frame";
import { dataImages, makeTexture, noteDataImage, texture2dSize } from "./images";
import { PixelFormat, textureFormatOf } from "./pixelFormat";
import { ImageId, NO_IMAGE } from "../handles";

function isDataFormat(format: PixelFormat): boolean {
	return format == PixelFormat.Rgba32f || format == PixelFormat.Rgba32ui;
}

export function doorMakeDataImage(width: int32, height: int32, format: int32): ImageId {
	const pixelFormat = format as PixelFormat;
	if (width <= 0 || height <= 0 || !isDataFormat(pixelFormat)) { return NO_IMAGE; }
	const texture = makeTexture({
		label: "makeDataImage",
		size: texture2dSize(width, height),
		format: textureFormatOf(pixelFormat),
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
		sampleCount: 1,
	}, false);
	if (texture.id == 0) { return NO_IMAGE; }
	noteDataImage({ id: texture.id as ImageId, width, height, format: pixelFormat });
	return texture.id as ImageId;
}

function updateDataImage<T>(image: ImageId, data: Readonly<Span<T>>, format: PixelFormat): int32 {
	for (const d of dataImages) {
		if (d.id != image) { continue; }
		if (d.format != format || data.length != (d.width as int64) * (d.height as int64) * 4) {
			return 0;
		}
		writeQueue().writeTexture(
			{ texture: { id: image } },
			data,
			{ offset: 0, bytesPerRow: d.width * 16, rowsPerImage: d.height },
			texture2dSize(d.width, d.height),
		);
		return 1;
	}
	return 0;
}

export function doorUpdateDataFloats(image: ImageId, data: Readonly<Span<float32>>): int32 {
	return updateDataImage(image, data, PixelFormat.Rgba32f);
}

export function doorUpdateDataWords(image: ImageId, data: Readonly<Span<uint32>>): int32 {
	return updateDataImage(image, data, PixelFormat.Rgba32ui);
}
