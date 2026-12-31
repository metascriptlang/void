import {
	BindingKind,
	GPUAddressMode,
	GPUCpuStage,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_RESOURCE_GROUP,
} from "../types.ms";
import { boundFacts, entryOf } from "../validate.ms";
import {
	bindGroupRecords,
	samplerRecords,
	slotIndex,
	textureRecords,
	viewRecords,
} from "../pool.ms";
import { bindGroups } from "../dummy/bindGroup";
import { ShaderSlot } from "../dummy/shader";
import { stop } from "../dummy/stop";
import { samplers } from "./sampler";
import { levelSide, texelOffset, texelSlot, textures } from "./texture";

struct Image {
	slot: int32;
	level: int32;
	first: int32;
	width: int32;
	height: int32;
	channels: int32;
	blueFirst: boolean;
}

enum Wrapping {
	Clamp,
	Repeat,
	Mirror,
}

struct Filter {
	nearest: boolean;
	wrapU: Wrapping;
	wrapV: Wrapping;
}

// What the draw's bind group holds, by binding.
let images: Image[GPU_MAX_BIND_GROUP_ENTRIES] = [];
let filters: Filter[GPU_MAX_BIND_GROUP_ENTRIES] = [];

export function bindImages(shader: ShaderSlot): void {
	if (shader.resourceCount == 0) {
		return;
	}
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]);
	for (let r = 0; r < shader.resourceCount; r++) {
		const resource = shader.resources[r];
		const entry = bindGroups[g].entries[entryOf(bindGroups[g], resource.binding)];
		if (resource.kind == BindingKind.Texture) {
			images[resource.binding] = imageOf(entry.textureView.id);
		} else if (resource.kind == BindingKind.Sampler) {
			filters[resource.binding] = filterOf(entry.sampler.id);
		}
	}
}

function imageOf(view: uint32): Image {
	const seen = viewRecords.slots[viewRecords.slotIndex(view)];
	const slot = texelSlot("a texture sample", seen.texture);
	const texture = textureRecords.slots[slot];
	const channels = match (texture.format) {
		"r8unorm" => 1,
		"rgba8unorm" | "bgra8unorm" => 4,
		_ => stop(`a texture sample of GPUTexture ${texture.id}, which is ${texture.format}`),
	};
	return {
		slot,
		level: seen.baseMip,
		first: texelOffset(texture, seen.baseMip, 0, 0, seen.baseLayer) as int32,
		width: levelSide(texture.width, seen.baseMip),
		height: levelSide(texture.height, seen.baseMip),
		channels,
		blueFirst: texture.format == "bgra8unorm",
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
		nearest: made.magFilter != "linear",
		wrapU: wrappingOf(made.addressModeU),
		wrapV: wrappingOf(made.addressModeV),
	};
}

export function widthOf(_stage: GPUCpuStage, texture: int32): int32 {
	return images[texture].width;
}

export function heightOf(_stage: GPUCpuStage, texture: int32): int32 {
	return images[texture].height;
}

function wrapped(at: int32, size: int32, mode: Wrapping): int32 {
	if (at >= 0 && at < size) {
		return at;
	}
	if (mode == Wrapping.Clamp) {
		return at < 0 ? 0 : size - 1;
	}
	const period = mode == Wrapping.Repeat ? size : size * 2;
	const within = ((at % period) + period) % period;
	return within < size ? within : period - 1 - within;
}

// A coordinate no texture reaches is held where an int32 still counts it.
function texelOf(at: float32): int32 {
	return Math.floor(Math.min(Math.max(at, -1.0e6), 1.0e6)) as int32;
}

// A GPU weighs a texel by a fraction of 8 bits (D3D11.3 functional specification, 7.18.8).
function subtexel(fraction: float32): float32 {
	return (Math.floor(fraction * 256.0 + 0.5) / 256.0) as float32;
}

function addTexel(stage: GPUCpuStage, image: Image, x: int32, y: int32, share: float32): void {
	const at = image.first + (y * image.width + x) * image.channels;
	const k: float32 = share / 255.0;
	const first = textures[image.slot].levels[image.level][at] as float32;
	if (image.channels == 1) {
		stage.texel[0] += first * k;
		stage.texel[3] += share;
		return;
	}
	const third = textures[image.slot].levels[image.level][at + 2] as float32;
	stage.texel[0] += (image.blueFirst ? third : first) * k;
	stage.texel[1] += (textures[image.slot].levels[image.level][at + 1] as float32) * k;
	stage.texel[2] += (image.blueFirst ? first : third) * k;
	stage.texel[3] += (textures[image.slot].levels[image.level][at + 3] as float32) * k;
}

export function sample(
	stage: GPUCpuStage,
	texture: int32,
	sampler: int32,
	u: float32,
	v: float32,
): void {
	const image = images[texture];
	const filter = filters[sampler];
	for (let c = 0; c < 4; c++) {
		stage.texel[c] = 0.0;
	}
	const x: float32 = u * (image.width as float32);
	const y: float32 = v * (image.height as float32);
	if (filter.nearest) {
		addTexel(
			stage,
			image,
			wrapped(texelOf(x), image.width, filter.wrapU),
			wrapped(texelOf(y), image.height, filter.wrapV),
			1.0,
		);
		return;
	}
	const left = texelOf(x - 0.5);
	const top = texelOf(y - 0.5);
	const right = subtexel(x - 0.5 - (left as float32));
	const low = subtexel(y - 0.5 - (top as float32));
	for (let corner = 0; corner < 4; corner++) {
		const dx = corner & 1;
		const dy = corner >> 1;
		const share: float32 = (dx == 1 ? right : 1.0 - right) * (dy == 1 ? low : 1.0 - low);
		if (share == 0.0) {
			continue;
		}
		addTexel(
			stage,
			image,
			wrapped(left + dx, image.width, filter.wrapU),
			wrapped(top + dy, image.height, filter.wrapV),
			share,
		);
	}
}
