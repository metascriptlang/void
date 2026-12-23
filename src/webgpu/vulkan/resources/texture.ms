import {
	vulkanCopyBufferToImage,
	vulkanImageCreate,
	vulkanImageDestroy,
	vulkanImageZero,
} from "../vulkan.h";
import {
	ACCESS_TRANSFER_WRITE,
	IMAGE_CREATE_CUBE_COMPATIBLE,
	IMAGE_TYPE_2D,
	IMAGE_TYPE_3D,
	LAYOUT_TRANSFER_DST,
	STAGE_TRANSFER,
} from "../constants";
import { FormatInfo, cubeCompatible, formatInfo, imageUsageFlags, textureRest } from "../conv";
import { MemoryKind } from "../memory";
import { streamOpen } from "../queue";
import { ResourceError, checked } from "../status";
import { TextureRest, copyFromBuffer, forgetTexture, initTexture } from "../tracker";
import { GPUTextureDescriptor, GPUTextureUsage, alignedToBlock, stop } from "../../types.ms";
import { TextureRecord, put, textureRecords, vacate } from "../../pool.ms";
import { hasFlag } from "../../types/flags.ms";
import { flushTracker, queued } from "./barriers";
import { freeMemory, placeImage } from "./placement";
import { retire } from "./retire";
import { RetiredKind, TextureNative, VulkanResources } from "./state";
import { upload, writeBytes } from "./upload";

// vkCmdClearColorImage takes no compressed image, so its levels are zeroed by copies, as Dawn does.
function zeroBlocks(
	ref r: VulkanResources,
	info: FormatInfo,
	texture: TextureRecord,
	native: uint64,
): Result<void, ResourceError> {
	const columns = alignedToBlock(texture.width, info.blockSide) / info.blockSide;
	const rows = alignedToBlock(texture.height, info.blockSide) / info.blockSide;
	const bytes = (columns as uint64) * (rows as uint64) * (info.texelBytes as uint64);
	const staged = try upload(r, bytes);
	const zeros: Vec<uint8> = new Array(bytes as number);
	try writeBytes(r, staged.memory, staged.offset, zeros);
	copyFromBuffer(r.queue, staged.native);
	try flushTracker(r.queue);
	for (let mip: int32 = 0; mip < texture.mipLevels; mip++) {
		const width = Math.max(1, texture.width >> mip) as uint32;
		const height = Math.max(1, texture.height >> mip) as uint32;
		try checked(vulkanCopyBufferToImage(
			staged.native,
			staged.offset,
			0,
			0,
			native,
			info.aspect,
			mip as uint32,
			0,
			0,
			0,
			0,
			1,
			width,
			height,
			1,
		));
	}
	return Result.ok(null);
}

function newImage(info: FormatInfo, texture: TextureRecord): Result<uint64, ResourceError> {
	const volume = texture.volume;
	const layers = texture.layers;
	const samples = texture.sampleCount;
	const cube = cubeCompatible(volume, texture.width, texture.height, layers, samples);
	let native: uint64 = 0;
	try checked(vulkanImageCreate(
		volume ? IMAGE_TYPE_3D : IMAGE_TYPE_2D,
		info.native,
		texture.width as uint32,
		texture.height as uint32,
		(volume ? layers : 1) as uint32,
		texture.mipLevels as uint32,
		(volume ? 1 : layers) as uint32,
		samples as uint32,
		imageUsageFlags(texture.usage, info.depth),
		cube ? IMAGE_CREATE_CUBE_COMPATIBLE : 0,
		native,
	));
	return Result.ok(native);
}

function zeroed(
	ref r: VulkanResources,
	info: FormatInfo,
	texture: TextureRecord,
	native: uint64,
	rest: TextureRest,
): Result<void, ResourceError> {
	initTexture(r.queue, native, rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE, LAYOUT_TRANSFER_DST);
	try flushTracker(r.queue);
	if (info.blockSide != 1) { return zeroBlocks(r, info, texture, native); }
	return checked(vulkanImageZero(native, rest.aspect));
}

function initialized(
	ref r: VulkanResources,
	info: FormatInfo,
	texture: TextureRecord,
	native: uint64,
	rest: TextureRest,
): Result<void, ResourceError> {
	try streamOpen(r.commandQueue);
	if (!texture.transient()) { return queued(r, zeroed(r, info, texture, native, rest)); }
	initTexture(r.queue, native, rest, rest.stages, rest.access, rest.layout);
	return queued(r, flushTracker(r.queue));
}

function transient(this texture: TextureRecord): boolean {
	return hasFlag(texture.usage, GPUTextureUsage.TRANSIENT_ATTACHMENT as int32);
}

export function createImage(
	ref r: VulkanResources,
	info: FormatInfo,
	texture: TextureRecord,
): Result<TextureNative, ResourceError> {
	const native = try newImage(info, texture);
	const kind = texture.transient() ? MemoryKind.LazilyAllocated : MemoryKind.DeviceLocal;
	const placed = placeImage(r, native, kind);
	if (!placed.ok) {
		vulkanImageDestroy(native);
		return Result.err(placed.error);
	}
	const rest = textureRest(texture.usage, info.aspect);
	const ready = initialized(r, info, texture, native, rest);
	if (!ready.ok) {
		freeMemory(r, placed.value);
		vulkanImageDestroy(native);
		return Result.err(ready.error);
	}
	return Result.ok({ native: native, info: info, rest: rest, memory: placed.value });
}

export function createTexture(
	ref r: VulkanResources,
	texture: TextureRecord,
	descriptor: GPUTextureDescriptor,
): Result<void, ResourceError> {
	const dimension: string | null = descriptor.dimension;
	if (dimension != null && dimension != "2d" && dimension != "3d") {
		stop(`GPUTextureDescriptor.dimension '${dimension}' is not supported`);
	}
	const info = formatInfo(texture.format, r.depthStencil, "GPUTextureDescriptor.format");
	put(r.textures, texture.id, try createImage(r, info, texture));
	return Result.ok(null);
}

export function destroyTexture(ref r: VulkanResources, id: uint32): void {
	const index = textureRecords.slotIndex(id);
	forgetTexture(r.tracker, r.textures[index].native);
	retire(r, RetiredKind.Image, r.textures[index].native, r.textures[index].memory);
	vacate(r.textures, id);
}
