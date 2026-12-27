import { dx12CopyBufferTexture, dx12CopyableFootprint, dx12MemoryZero } from "../d3d12.h";
import { FormatInfo, copyableFormat, formatInfo, has } from "../conv.ms";
import { FrameRing, NativeError, checked, stop } from "../frame.ms";
import { allocateTexture, releaseAfterUse } from "../memory.ms";
import {
	STATE_COPY_DEST,
	SubresourceRange,
	flushTransitions,
	trackTexture,
	transitionRange,
	untrack,
} from "../tracker.ms";
import { GPUTextureUsage, alignedToBlock } from "../../types.ms";
import { TextureRecord, put, slotOf, textureRecords, vacate } from "../../pool.ms";
import { NO_TARGET, Resources, TextureNative } from "./state.ms";
import { upload } from "./upload.ms";

@include("d3d12.h");
export extern const TEXTURE_DATA_PLACEMENT_ALIGNMENT: uint64
	from "D3D12_TEXTURE_DATA_PLACEMENT_ALIGNMENT";
extern const RESOURCE_FLAG_ALLOW_RENDER_TARGET: uint32
	from "D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET";
extern const RESOURCE_FLAG_ALLOW_DEPTH_STENCIL: uint32
	from "D3D12_RESOURCE_FLAG_ALLOW_DEPTH_STENCIL";
extern const RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS: uint32
	from "D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS";

struct PlacedTexture {
	texture: TextureNative;
	holdsOldBytes: boolean;
}

struct Footprint {
	rowPitch: uint32;
	rows: uint32;
	rowBytes: uint64;
	bytes: uint64;
}

function textureFlags(texture: TextureRecord, info: FormatInfo): uint32 {
	let flags: uint32 = 0;
	if (has(texture.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32)) {
		flags |= info.depth ? RESOURCE_FLAG_ALLOW_DEPTH_STENCIL : RESOURCE_FLAG_ALLOW_RENDER_TARGET;
	}
	if (has(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32)) {
		if (info.depth || info.texture != info.renderTarget || texture.sampleCount > 1) {
			stop(
				`STORAGE_BINDING on GPUTexture ${texture.id} needs a single-sample color format ` +
					`that is not sRGB on d3d12`,
			);
		}
		flags |= RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS;
	}
	return flags;
}

export function createTexture(
	ref r: Resources,
	ring: FrameRing,
	texture: TextureRecord,
): Result<void, NativeError> {
	const info = formatInfo(texture.format);
	const flags = textureFlags(texture, info);
	const pooled = flags == 0 && !info.depth && texture.sampleCount == 1;
	const made = try placeTexture(r, texture, info, flags, pooled);
	put(r.textures, texture.id, made.texture);
	if (made.holdsOldBytes) { return zeroTexture(r, ring, texture); }
	return Result.ok(null);
}

export function makeTexture(
	ref r: Resources,
	texture: TextureRecord,
): Result<TextureNative, NativeError> {
	const info = formatInfo(texture.format);
	const made = try placeTexture(r, texture, info, textureFlags(texture, info), false);
	return Result.ok(made.texture);
}

function placeTexture(
	ref r: Resources,
	texture: TextureRecord,
	info: FormatInfo,
	flags: uint32,
	pooled: boolean,
): Result<PlacedTexture, NativeError> {
	const made = try allocateTexture(
		r.memory,
		texture.volume,
		texture.width as uint32,
		texture.height as uint32,
		texture.layers as uint32,
		texture.mipLevels as uint32,
		info.texture,
		texture.sampleCount as uint32,
		flags,
		pooled,
	);
	const layers = texture.volume ? 1 : texture.layers;
	const tracked = trackTexture(
		r.tracker,
		made.native,
		texture.mipLevels,
		layers,
		info.stencil ? 2 : 1,
	);
	return Result.ok({
		texture: {
			native: made.native,
			placement: made.placement,
			info: info,
			tracked: tracked,
			target: NO_TARGET,
		},
		holdsOldBytes: made.holdsOldBytes,
	});
}

function zeroTexture(
	ref r: Resources,
	ring: FrameRing,
	texture: TextureRecord,
): Result<void, NativeError> {
	const index = slotOf(texture.id);
	const side = r.textures[index].info.blockSide;
	const format = copyableFormat(r.textures[index].info);
	const footprint = try footprintOf(r, format, texture.width, texture.height);
	const staged = try upload(r, ring.slot(), footprint.bytes, TEXTURE_DATA_PLACEMENT_ALIGNMENT);
	try checked(dx12MemoryZero(staged.pointer, footprint.bytes));
	const layers = texture.volume ? 1 : texture.layers;
	useSubresources(
		r,
		texture,
		{ baseMip: 0, mips: texture.mipLevels, baseLayer: 0, layers: layers },
		STATE_COPY_DEST,
	);
	try checked(flushTransitions(r.tracker, ring.list));
	for (let mip: int32 = 0; mip < texture.mipLevels; mip++) {
		const width = alignedToBlock(Math.max(1, texture.width >> mip), side) as uint32;
		const height = alignedToBlock(Math.max(1, texture.height >> mip), side) as uint32;
		const images = texture.volume ? Math.max(1, texture.layers >> mip) : texture.layers;
		for (let z: int32 = 0; z < images; z++) {
			try checked(dx12CopyBufferTexture(
				ring.list,
				1,
				r.textures[index].native,
				texture.subresourceOf(mip, z),
				0,
				0,
				texture.sliceOf(z),
				staged.native,
				staged.offset,
				format,
				width,
				height,
				footprint.rowPitch,
				0,
				0,
				width,
				height,
			));
		}
	}
	return Result.ok(null);
}

export function destroyTexture(ref r: Resources, ref ring: FrameRing, id: uint32): void {
	const index = textureRecords.slotIndex(id);
	releaseAfterUse(r.memory, ring, r.textures[index].native, r.textures[index].placement);
	untrack(r.tracker, r.textures[index].tracked);
	vacate(r.textures, id);
}

export function useSubresources(
	ref r: Resources,
	texture: TextureRecord,
	range: SubresourceRange,
	state: uint32,
): void {
	transitionRange(r.tracker, r.textures[slotOf(texture.id)].tracked, state, range);
}

export function subresourceOf(this texture: TextureRecord, mipLevel: int32, z: int32): uint32 {
	return (texture.volume ? mipLevel : mipLevel + z * texture.mipLevels) as uint32;
}

export function sliceOf(this texture: TextureRecord, z: int32): uint32 {
	return (texture.volume ? z : 0) as uint32;
}

export function footprintOf(
	r: Resources,
	format: int32,
	width: int32,
	height: int32,
): Result<Footprint, NativeError> {
	let rowPitch: uint32 = 0;
	let rows: uint32 = 0;
	let rowBytes: uint64 = 0;
	let bytes: uint64 = 0;
	try checked(dx12CopyableFootprint(
		r.device,
		format,
		width as uint32,
		height as uint32,
		rowPitch,
		rows,
		rowBytes,
		bytes,
	));
	return Result.ok({ rowPitch: rowPitch, rows: rows, rowBytes: rowBytes, bytes: bytes });
}
