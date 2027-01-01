// The textures, samplers and storage buffers a draw's bind group holds, by binding.
import {
	BindingKind,
	GPUAddressMode,
	GPUCpuStage,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_RESOURCE_GROUP,
	textureFormatFacts,
} from "../types.ms";
import { boundFacts, entryOf } from "../validate.ms";
import {
	bindGroupRecords,
	bufferRecords,
	samplerRecords,
	slotIndex,
	textureRecords,
	viewRecords,
} from "../pool.ms";
import { bindGroups } from "../dummy/bindGroup";
import { buffers } from "../dummy/buffer";
import { ShaderSlot } from "../dummy/shader";
import { stop } from "../dummy/stop";
import { floatAt as floatOfBytes } from "../dummy/bytes.ms";
import { Comparison, comparisonOf, depthsOf } from "./depth";
import { TexelLayout, Texels, texelLayout, wordAt as wordOfBytes } from "./format";
import { samplers } from "./sampler";
import { levelSide, texelSlot } from "./texture";

export struct Image {
	slot: int32;
	// The view's first level and layer, and how many it has.
	level: int32;
	levels: int32;
	layer: int32;
	layers: int32;
	// The size of the texture's own first level.
	width: int32;
	height: int32;
	cube: boolean;
	depth: boolean;
	layout: TexelLayout;
}

export enum Wrapping {
	Clamp,
	Repeat,
	Mirror,
}

export struct Filter {
	magNearest: boolean;
	minNearest: boolean;
	mipLinear: boolean;
	wrapU: Wrapping;
	wrapV: Wrapping;
	lodMin: float32;
	lodMax: float32;
	anisotropy: int32;
	comparison: Comparison;
}

struct Stored {
	slot: int32;
	offset: int32;
	words: int32;
}

export let images: Image[GPU_MAX_BIND_GROUP_ENTRIES] = [];
export let filters: Filter[GPU_MAX_BIND_GROUP_ENTRIES] = [];
let stored: Stored[GPU_MAX_BIND_GROUP_ENTRIES] = [];

// Binds what the shader reads, and answers whether one of its textures has levels to choose from.
export function bindResources(shader: ShaderSlot): boolean {
	let leveled = false;
	if (shader.resourceCount == 0) {
		return leveled;
	}
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]);
	for (let r = 0; r < shader.resourceCount; r++) {
		const resource = shader.resources[r];
		const entry = bindGroups[g].entries[entryOf(bindGroups[g], resource.binding)];
		if (resource.kind == BindingKind.Texture) {
			images[resource.binding] = imageOf(entry.textureView.id);
			leveled = leveled || images[resource.binding].levels > 1;
		} else if (resource.kind == BindingKind.Sampler) {
			filters[resource.binding] = filterOf(entry.sampler.id);
			leveled =
				leveled ||
				filters[resource.binding].magNearest != filters[resource.binding].minNearest;
		} else if (resource.kind == BindingKind.StorageBuffer) {
			const slot = bufferRecords.slotIndex(entry.buffer.id);
			const left = bufferRecords.slots[slot].size - entry.offset;
			const bytes = entry.size > 0 ? entry.size : left;
			stored[resource.binding] = {
				slot,
				offset: entry.offset as int32,
				words: (bytes / 4) as int32,
			};
		}
	}
	return leveled;
}

function imageOf(view: uint32): Image {
	const seen = viewRecords.slots[viewRecords.slotIndex(view)];
	const slot = textureRecords.slotIndex(seen.texture);
	const texture = textureRecords.slots[slot];
	const layout = texelLayout(texture.format);
	const depth = textureFormatFacts(texture.format).depth;
	if (texture.volume || (layout.texels == Texels.Unknown && !depth)) {
		stop(
			`a texture sample of GPUTexture ${texture.id}, which is ` +
				`${texture.volume ? "a volume" : texture.format}`,
		);
	}
	if (depth) {
		for (let level = 0; level < seen.mipCount; level++) {
			depthsOf(slot, seen.baseMip + level);
		}
	} else {
		texelSlot("a texture sample", seen.texture);
	}
	return {
		slot,
		level: seen.baseMip,
		levels: seen.mipCount,
		layer: seen.baseLayer,
		layers: seen.layerCount,
		width: texture.width,
		height: texture.height,
		cube: seen.dimension == "cube" || seen.dimension == "cube-array",
		depth,
		layout,
	};
}

function wrappingOf(mode: GPUAddressMode | null): Wrapping {
	return mode == null || mode == "clamp-to-edge"
		? Wrapping.Clamp
		: mode == "repeat"
			? Wrapping.Repeat
			: Wrapping.Mirror;
}

function filterOf(id: uint32): Filter {
	const made = samplers[samplerRecords.slotIndex(id)];
	return {
		magNearest: made.magFilter != "linear",
		minNearest: made.minFilter != "linear",
		mipLinear: made.mipmapFilter == "linear",
		wrapU: wrappingOf(made.addressModeU),
		wrapV: wrappingOf(made.addressModeV),
		lodMin: made.lodMinClamp,
		lodMax: made.lodMaxClamp,
		anisotropy: made.maxAnisotropy,
		comparison: comparisonOf(made.compare ?? "always"),
	};
}

export function widthAt(image: Image, level: int32): int32 {
	return levelSide(image.width, image.level + level);
}

export function heightAt(image: Image, level: int32): int32 {
	return levelSide(image.height, image.level + level);
}

export function widthOf(_stage: GPUCpuStage, texture: int32, level: int32): int32 {
	return widthAt(images[texture], level);
}

export function heightOf(_stage: GPUCpuStage, texture: int32, level: int32): int32 {
	return heightAt(images[texture], level);
}

export function layersOf(_stage: GPUCpuStage, texture: int32): int32 {
	return images[texture].cube ? images[texture].layers / 6 : images[texture].layers;
}

export function levelsOf(_stage: GPUCpuStage, texture: int32): int32 {
	return images[texture].levels;
}

export function wordsOf(_stage: GPUCpuStage, buffer: int32): int32 {
	return stored[buffer].words;
}

export function wordAt(_stage: GPUCpuStage, buffer: int32, at: int32): uint32 {
	return wordOfBytes(buffers[stored[buffer].slot].bytes, stored[buffer].offset + at * 4);
}

export function floatAt(_stage: GPUCpuStage, buffer: int32, at: int32): float32 {
	return floatOfBytes(buffers[stored[buffer].slot].bytes, stored[buffer].offset + at * 4);
}
