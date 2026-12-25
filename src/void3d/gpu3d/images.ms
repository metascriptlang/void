import {
	doorDestroyImage,
	doorImageAlive,
	doorMakeImage,
	doorMakeTexture,
	doorTextureHeight,
	doorTextureWidth,
	doorUpdateTextureOf,
} from "../../gpu/doorGpu.ms";
import { PixelFormat } from "../../gpu/door";
import { ImageId } from "../../gpu/handles";

export function makeImage(rgba: Readonly<Span<uint32>>, width: int32, height: int32): ImageId {
	return doorMakeImage(rgba, width, height);
}

// An RGBA8 image the CPU rewrites with updateImage; its pixels start undefined.
export function makeDynamicImage(width: int32, height: int32): ImageId {
	return doorMakeTexture(width, height, PixelFormat.Rgba8 as int32, []);
}

// One update per image per frame, before any pass samples it, as sokol allows; `rgba` shorter
// than the image is ignored.
export function updateImage(image: ImageId, rgba: Readonly<Span<uint32>>): void {
	if (doorImageAlive(image) == 0) { return; }
	const texels = (doorTextureWidth(image) as int64) * (doorTextureHeight(image) as int64);
	if ((rgba.length as int64) < texels) { return; }
	doorUpdateTextureOf(image, rgba[0..texels]);
}

export function destroyImage(image: ImageId): void { doorDestroyImage(image); }
