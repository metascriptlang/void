import { height, isAlive, width, writeTexture } from "../../webgpu/device.ms";
import { GPUTexture, GPUTextureUsage } from "../../webgpu/types.ms";
import { stop } from "../stop";
import { writeQueue } from "./frame";
import { makeTexture, texture2dSize } from "./images";
import { PixelFormat, textureFormatOf } from "./pixelFormat";
import { DOOR_STAT_IMAGE_BYTES, countStat } from "./stats";
import { ImageId, NO_IMAGE } from "../handles";

// A sampled texture of PixelFormat `format`; `data` empty leaves it to doorUpdateTexture.
export function doorMakeTexture(
	width: int32,
	height: int32,
	format: int32,
	data: Readonly<Span<uint8>>,
): ImageId {
	if (width <= 0 || height <= 0) { return NO_IMAGE; }
	const texture = makeTexture({
		label: "makeTexture",
		size: texture2dSize(width, height),
		format: textureFormatOf(format as PixelFormat),
		usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST |
			GPUTextureUsage.COPY_SRC,
		sampleCount: 1,
	}, false);
	if (texture.id != 0 && data.length > 0) { doorUpdateTexture(texture.id as ImageId, data); }
	return texture.id as ImageId;
}

// sokol's sg_update_image: the whole texture, `data` exactly its rows.
export function doorUpdateTexture(id: ImageId, data: Readonly<Span<uint8>>): void {
	doorUpdateTextureOf(id, data);
}

export function doorUpdateTextureOf<T>(id: ImageId, data: Readonly<Span<T>>): void {
	const texture: GPUTexture = { id };
	if (!texture.isAlive()) { return; }
	const width = texture.width();
	const height = texture.height();
	const bytes = (data.length as int64) * (sizeof(T) as int64);
	if (bytes % (height as int64) != 0) {
		stop(`updateTexture of ${bytes} bytes is not whole rows of a texture ${height} high`);
	}
	const rowBytes = bytes / (height as int64);
	countStat(DOOR_STAT_IMAGE_BYTES, bytes);
	writeQueue().writeTexture(
		{ texture },
		data,
		{ offset: 0, bytesPerRow: rowBytes as int32, rowsPerImage: height },
		texture2dSize(width, height),
	);
}

// A partial sampled-texture write: `data` starts at the rectangle's first texel and holds rows
// `bytesPerRow` apart, the last one only as far as the rectangle's width.
export function doorUpdateTextureRect(
	id: ImageId,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
	bytesPerRow: int32,
	data: Readonly<Span<uint8>>,
): void {
	const texture: GPUTexture = { id };
	if (!texture.isAlive()) { return; }
	countStat(DOOR_STAT_IMAGE_BYTES, data.length as int64);
	writeQueue().writeTexture(
		{ texture, origin: { x, y, z: 0 } },
		data,
		{ offset: 0, bytesPerRow, rowsPerImage: height },
		texture2dSize(width, height),
	);
}

export function doorTextureWidth(id: ImageId): int32 {
	if (id == NO_IMAGE) { return 0; }
	const texture: GPUTexture = { id };
	return texture.width();
}

export function doorTextureHeight(id: ImageId): int32 {
	if (id == NO_IMAGE) { return 0; }
	const texture: GPUTexture = { id };
	return texture.height();
}
