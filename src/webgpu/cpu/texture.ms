import {
	GPUColor,
	GPUExtent3D,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTexture,
	GPUTextureDescriptor,
	textureFormatFacts,
} from "../types.ms";
import { checkedTextureWrite } from "../validate/copy.ms";
import { TextureRecord, put, slotIndex, textureRecords, vacate } from "../pool.ms";
import { copyBytes, storeElements } from "../dummy/bytes.ms";
import { createTexture as checkTexture } from "../dummy/texture";
import { stop } from "../dummy/stop";
import { isDrawable, texelLayout, writeTexel } from "./format";

export { createView, destroyView } from "../dummy/texture";

// Each level's texels, layer after layer, rows top first. A multisampled texture holds one sample
// a texel.
struct TextureSlot {
	levels: Vec<Vec<uint8>>;
	// A depth texture's levels, made when a pass first tests against them (depth.ms).
	depths: Vec<Vec<float32>>;
	stencils: Vec<Vec<uint8>>;
}

export let textures: Vec<TextureSlot> = [{}];

export function levelSide(side: int32, level: int32): int32 { return Math.max(1, side >> level); }

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	checkTexture(texture, descriptor);
	allocateTexels(texture);
}

export function allocateTexels(texture: TextureRecord): void {
	let slot: TextureSlot = {};
	const format = textureFormatFacts(texture.format);
	if (!format.depth) {
		for (let level = 0; level < texture.mipLevels; level++) {
			const layers = texture.volume ? levelSide(texture.layers, level) : texture.layers;
			const texels = (levelSide(texture.width, level) as int64) *
				(levelSide(texture.height, level) as int64) * (layers as int64);
			slot.levels.push(new Array(texels * (format.blockBytes as int64)));
		}
	}
	put(textures, texture.id, slot);
}

export function destroyTexture(texture: GPUTexture): void { vacate(textures, texture.id); }

// The slot whose texels a copy or a clear reaches.
export function texelSlot(call: string, id: uint32): int32 {
	const index = textureRecords.slotIndex(id);
	if (textures[index].levels.length == 0) {
		stop(`${call} of GPUTexture ${id}, which is ${textureRecords.slots[index].format}: the CPU ` +
			"device keeps no bytes of a depth texture");
	}
	return index;
}

export function texelOffset(
	texture: TextureRecord, level: int32, x: int32, y: int32, layer: int32,
): int64 {
	const width = levelSide(texture.width, level) as int64;
	const rows = (layer as int64) * (levelSide(texture.height, level) as int64) + (y as int64);
	return (rows * width + (x as int64)) *
		(textureFormatFacts(texture.format).blockBytes as int64);
}

export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	const index = texelSlot("writeTexture", destination.texture.id);
	const texture = textureRecords.slots[index];
	if (texture.sampleCount != 1) {
		stop(`writeTexture on GPUTexture ${texture.id}, which is multisampled`);
	}
	const texel = textureFormatFacts(texture.format).blockBytes;
	const dataBytes = (data.length as int64) * (sizeof T as int64);
	const pitch = checkedTextureWrite(destination, dataBytes, layout, size, texel, 1) as int64;
	let bytes: Vec<uint8> = new Array(dataBytes);
	storeElements(bytes, 0, data);
	const rowBytes = (size.width as int64) * (texel as int64);
	const level = destination.mipLevel;
	const origin = destination.origin;
	for (let image = 0; image < size.depthOrArrayLayers; image++) {
		for (let y = 0; y < size.height; y++) {
			const row = (image as int64) * (layout.rowsPerImage as int64) + (y as int64);
			copyBytes(
				textures[index].levels[level],
				texelOffset(texture, level, origin.x, origin.y + y, origin.z + image),
				bytes,
				layout.offset + row * pitch,
				rowBytes,
			);
		}
	}
}

export function clearLayer(id: uint32, level: int32, layer: int32, color: GPUColor): void {
	const index = texelSlot("a clear", id);
	const texture = textureRecords.slots[index];
	const layout = texelLayout(texture.format);
	if (!isDrawable(texture.format)) {
		stop(`a clear of GPUTexture ${id}, which is ${texture.format}`);
	}
	const from = texelOffset(texture, level, 0, 0, layer) as int32;
	const to = texelOffset(texture, level, 0, 0, layer + 1) as int32;
	const texel: float32[] = [
		color.r as float32,
		color.g as float32,
		color.b as float32,
		color.a as float32,
	];
	writeTexel(textures[index].levels[level], from, layout, texel, 15);
	repeatTexel(textures[index].levels[level][from .. to], layout.bytes);
}

// Fills a layer with its first texel.
function repeatTexel(texels: Span<uint8>, bytes: int32): void {
	if (bytes == 4) {
		const first = texels[0];
		const second = texels[1];
		const third = texels[2];
		const fourth = texels[3];
		for (let at = 4; at + 3 < texels.length; at += 4) {
			texels[at] = first;
			texels[at + 1] = second;
			texels[at + 2] = third;
			texels[at + 3] = fourth;
		}
		return;
	}
	for (let at = bytes; at < texels.length; at++) {
		texels[at] = texels[at - bytes];
	}
}
