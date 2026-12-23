import { GPUExtent3D, GPUTexture, GPUTextureDescriptor, GPUTextureUsage } from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { TextureRecord, put, slotIndex, textureRecords, vacate } from "../pool.ms";
import { bound, computeBound } from "./bound";
import { INFLIGHT_SLOTS } from "./buffer";
import {
	cacheBindTextureSampler,
	cacheInvalidateTextureSampler,
	cacheRestoreUnit0,
	cacheStoreUnit0,
} from "./cache";
import {
	GL_RENDERBUFFER,
	GL_SRGB8_ALPHA8,
	GL_TEXTURE,
	GL_TEXTURE_2D,
	GL_TEXTURE_2D_ARRAY,
	GL_TEXTURE_3D,
	GL_TEXTURE_CUBE_MAP,
	GL_TEXTURE_CUBE_MAP_POSITIVE_X,
} from "./constants";
import { stopOnNoCompute } from "./context";
import { FormatInfo, formatInfo } from "./conv";
import { nameObject } from "./debugGroup";
import { deferGlErrorCheck } from "./errors";
import { lacksColorBufferFloat, multisampleTarget, storeMultisampleTexture } from "./profile";
import { stop, stopOnMember } from "./stop";
import {
	oglCreateRenderbufferUncached,
	oglCreateTexture,
	oglDeleteRenderbuffer,
	oglDeleteTexture,
	oglTexStorage,
	oglTextureNative,
} from "./glCalls";

struct TextureSlot {
	info: FormatInfo;
	cubeMap: boolean;
	baseLevel: int32;
	maxLevel: int32;
	target: int32;
	names: uint32[2];
	slotCount: int32;
	activeSlot: int32;
}

export let textures: Vec<TextureSlot> = [{}];

@inline export function textureName(index: int32): uint32 {
	return textures[index].names[textures[index].activeSlot];
}

function checkTextureDescriptor(
	texture: TextureRecord,
	descriptor: GPUTextureDescriptor,
	info: FormatInfo,
): void {
	const dimension: string | null = descriptor.dimension;
	if (dimension != null && dimension != "2d" && dimension != "3d") {
		stopOnMember("GPUTextureDescriptor.dimension", dimension);
	}
	if (texture.sampleCount != 1 && texture.sampleCount != 4) {
		stopOnMember("GPUTextureDescriptor.sampleCount", `${texture.sampleCount}`);
	}
	if (hasFlag(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32)) {
		stopOnNoCompute("GPUTextureUsage.STORAGE_BINDING");
		if (info.depth || info.internalFormat == GL_SRGB8_ALPHA8 || texture.sampleCount > 1) {
			stop("STORAGE_BINDING needs a single-sample color format that is not sRGB on gl");
		}
	}
	if (!hasFlag(texture.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32)) { return; }
	if (info.integer) {
		stop(
			`${descriptor.format} as RENDER_ATTACHMENT is not ported to gl: clearing an integer ` +
				"target needs glClearBufferuiv or glClearBufferiv",
		);
	}
	if (lacksColorBufferFloat(info)) {
		stop(
			`${descriptor.format} as RENDER_ATTACHMENT needs EXT_color_buffer_float, which the ` +
				"GLES backend does not query yet",
		);
	}
}

function targetOf(texture: TextureRecord, cubeMap: boolean): int32 {
	if (texture.volume) { return GL_TEXTURE_3D; }
	if (cubeMap) { return GL_TEXTURE_CUBE_MAP; }
	if (texture.layers > 1 || texture.arrayBinding) { return GL_TEXTURE_2D_ARRAY; }
	return texture.sampleCount > 1 ? multisampleTarget() : GL_TEXTURE_2D;
}

function rotates(this texture: TextureRecord): boolean {
	return hasFlag(texture.usage, GPUTextureUsage.COPY_DST as int32) &&
		!hasFlag(texture.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32) &&
		!hasFlag(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32) &&
		texture.mipLevels == 1 &&
		texture.layers == 1 &&
		!texture.volume;
}

function newStorage(texture: TextureRecord, target: int32, internalFormat: int32): uint32 {
	if (target == GL_RENDERBUFFER) {
		return oglCreateRenderbufferUncached(
			texture.sampleCount,
			internalFormat,
			texture.width,
			texture.height,
		);
	}
	const name = oglCreateTexture();
	cacheStoreUnit0();
	cacheBindTextureSampler(0, target, name, 0);
	if (texture.sampleCount > 1) {
		storeMultisampleTexture(
			target,
			texture.sampleCount,
			internalFormat,
			texture.width,
			texture.height,
		);
	} else {
		oglTexStorage(
			target,
			texture.mipLevels,
			internalFormat,
			texture.width,
			texture.height,
			texture.layers,
		);
	}
	cacheRestoreUnit0();
	return name;
}

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	const info = formatInfo(descriptor.format, "GPUTextureDescriptor.format");
	checkTextureDescriptor(texture, descriptor, info);
	const cubeMap = texture.cube && texture.layers == 6 && !texture.arrayBinding;
	let slot: TextureSlot = {
		info: info,
		cubeMap: cubeMap,
		maxLevel: texture.mipLevels - 1,
		target: targetOf(texture, cubeMap),
		slotCount: texture.rotates() ? INFLIGHT_SLOTS : 1,
	};
	for (let s = 0; s < slot.slotCount; s++) {
		slot.names[s] = newStorage(texture, slot.target, info.internalFormat);
		nameObject(
			slot.target == GL_RENDERBUFFER ? GL_RENDERBUFFER : GL_TEXTURE,
			slot.names[s],
			descriptor.label,
		);
	}
	deferGlErrorCheck("createTexture", descriptor.label);
	put(textures, texture.id, slot);
}

export function destroyTexture(texture: GPUTexture): void {
	const index = textureRecords.slotIndex(texture.id);
	if (textures[index].target == GL_RENDERBUFFER) {
		oglDeleteRenderbuffer(textures[index].names[0]);
		vacate(textures, texture.id);
		return;
	}
	for (let s = 0; s < textures[index].slotCount; s++) {
		cacheInvalidateTextureSampler(textures[index].names[s], 0);
		oglDeleteTexture(textures[index].names[s]);
	}
	vacate(textures, texture.id);
}

export function nativeTexture(texture: GPUTexture): Ptr<void> {
	const t = textureRecords.slotIndex(texture.id);
	if (textureRecords.slots[t].swapchainView != 0) {
		stop("the swapchain texture is the default framebuffer and has no GL texture");
	}
	return oglTextureNative(textureName(t));
}

export function rotateOnWholeWrite(index: int32, size: GPUExtent3D): void {
	const wholeTexture = textures[index].slotCount > 1 &&
		size.width == textureRecords.slots[index].width &&
		size.height == textureRecords.slots[index].height;
	if (wholeTexture) {
		textures[index].activeSlot = (textures[index].activeSlot + 1) % textures[index].slotCount;
		bound.resourcesDirty = true;
		computeBound.dirty = true;
	}
}

@inline export function imageTarget(target: int32, layer: int32): int32 {
	return target == GL_TEXTURE_CUBE_MAP ? GL_TEXTURE_CUBE_MAP_POSITIVE_X + layer : target;
}
