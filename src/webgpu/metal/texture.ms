import {
	GPUExtent3D,
	GPUTexelCopyBufferLayout,
	GPUTexelCopyTextureInfo,
	GPUTexture,
	GPUTextureDescriptor,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDescriptor,
	checkedTexelWritePitch,
	labelOf,
	labelText,
	sizeInsideMip,
} from "../types.ms";
import {
	TextureRecord,
	ViewRecord,
	put,
	record,
	slotIndex,
	textureRecords,
	vacate,
	viewRecords,
} from "../pool.ms";
import { computePassOpen, currentFrame, renderPassOpen } from "../validate.ms";
import { MTLTextureType } from "./constants";
import { FormatInfo, formatInfo, has } from "./conv";
import { device } from "./device";
import { DispatchTurns } from "./dispatchTurns";
import { beginFrame, commandBuffer, openUploads, uploads } from "./frame";
import { stop, stopOnMember } from "./stop";
import {
	MtlBufferImpl,
	MtlCommandBufferImpl,
	MtlTextureImpl,
	mtlBlitBufferToTexture,
	mtlNewStagingBuffer,
	mtlNewTexture,
	mtlNewTextureView,
	mtlReleaseBuffer,
	mtlReleaseTexture,
	mtlSetLabel,
	mtlSupportsSampleCount,
	mtlTextureNative,
} from "./metal.h";

export const NO_TEXTURE = null as unknown as Ptr<MtlTextureImpl>;

struct TextureSlot {
	native: Ptr<MtlTextureImpl>;
	gpuUseFrame: int64;
	turns: DispatchTurns;
}

struct ViewSlot {
	viewType: MTLTextureType;
	direct: boolean;
	native: Ptr<MtlTextureImpl>;
	swapchainTexture: Ptr<MtlTextureImpl>;
	swapchainResolve: Ptr<MtlTextureImpl>;
}

export struct TexelSource {
	buffer: Ptr<MtlBufferImpl>;
	offset: int64;
	bytesPerRow: int32;
	bytesPerImage: int64;
}

export let textures: Vec<TextureSlot> = [{}];
export let views: Vec<ViewSlot> = [{}];

export function createTexture(texture: TextureRecord, descriptor: GPUTextureDescriptor): void {
	const info = formatInfo(descriptor.format, "GPUTextureDescriptor.format");
	const dimension: string | null = descriptor.dimension;
	if (dimension != null && dimension != "2d" && dimension != "3d") {
		stopOnMember("GPUTextureDescriptor.dimension", dimension);
	}
	const sampleCount = texture.sampleCount;
	if (sampleCount != 1 && mtlSupportsSampleCount(device, sampleCount) == 0) {
		stopOnMember("GPUTextureDescriptor.sampleCount", `${sampleCount}`);
	}
	const attachment = has(texture.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32);
	const storage = has(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32);
	if (storage && (sampleCount != 1 || info.depth)) {
		stop("GPUTextureUsage.STORAGE_BINDING takes a single-sample colour texture");
	}
	const native = mtlNewTexture(
		device,
		texture.width,
		texture.height,
		texture.layers,
		texture.mipLevels,
		texture.naturalType() as int32,
		info.pixel as int32,
		sampleCount,
		attachment ? 1 : 0,
		storage ? 1 : 0,
	);
	if (native == null) {
		stop(`newTextureWithDescriptor failed for ${labelOf(descriptor.label)}`);
	}
	mtlSetLabel(native as Ptr<void>, labelText(descriptor.label));
	put(textures, texture.id, { native: native, gpuUseFrame: -1 });
}

function naturalType(this texture: TextureRecord): MTLTextureType {
	if (texture.volume) { return MTLTextureType.ThreeD; }
	if (texture.sampleCount > 1) { return MTLTextureType.TwoDMultisample; }
	return texture.layers > 1 ? MTLTextureType.TwoDArray : MTLTextureType.TwoD;
}

export function destroyTexture(texture: GPUTexture): void {
	mtlReleaseTexture(textures[textureRecords.slotIndex(texture.id)].native);
	vacate(textures, texture.id);
}

export function useTexture(index: int32): Ptr<MtlTextureImpl> {
	textures[index].gpuUseFrame = currentFrame();
	return textures[index].native;
}

export function nativeTexture(texture: GPUTexture): Ptr<void> {
	return mtlTextureNative(useTexture(textureRecords.slotIndex(texture.id)));
}

// A sampled texture is Private as wgpu-hal makes every texture (metal/device.rs:559-572 at
// 4fb3cca), so every write is a staging buffer and a blit. It goes to the upload command buffer,
// committed ahead of the frame's, as wgpu-core encodes it into pending writes
// (device/queue.rs:1051-1214), unless a command of this frame already uses the texture: then the
// blit joins the frame's command buffer behind that use, which no blit can do inside a pass.
export function writeTexture<T>(
	destination: GPUTexelCopyTextureInfo,
	data: Readonly<Span<T>>,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): void {
	const index = textureRecords.slotIndex(destination.texture.id);
	const bytes = (data.length as int64) * (sizeof T as int64);
	const info = formatInfo(textureRecords.slots[index].format, "texture format");
	const bytesPerRow = textureCopyPitch(
		textureRecords.slots[index],
		info,
		bytes,
		destination,
		layout,
		size,
	);
	const bytesPerImage = (bytesPerRow as int64) * (layout.rowsPerImage as int64);
	const rows = size.height / info.blockSide;
	const rowBytes = size.width / info.blockSide * info.blockBytes;
	const span = bytesPerImage * ((size.depthOrArrayLayers - 1) as int64) +
		(bytesPerRow as int64) * ((rows - 1) as int64) +
		(rowBytes as int64);
	const commands = writeCommands(index, size);
	const staging = mtlNewStagingBuffer(device, data[0], layout.offset, span);
	if (staging == null) {
		stop(`newBufferWithBytes failed for the write to GPUTexture ${destination.texture.id}`);
	}
	const texels: TexelSource = {
		buffer: staging,
		offset: 0,
		bytesPerRow: bytesPerRow,
		bytesPerImage: bytesPerImage,
	};
	const inside = sizeInsideMip(
		size,
		textureRecords.slots[index].width,
		textureRecords.slots[index].height,
		destination,
	);
	blitIntoTexture(commands, texels, index, destination, inside);
	mtlReleaseBuffer(staging);
}

function writeCommands(index: int32, size: GPUExtent3D): Ptr<MtlCommandBufferImpl> {
	if (textures[index].gpuUseFrame != currentFrame()) {
		openUploads();
		return uploads;
	}
	if (renderPassOpen() || computePassOpen()) {
		stop(
			`writeTexture of ${size.width}x${size.height} on GPUTexture ` +
				`${textureRecords.slots[index].id} inside a pass: a command of this frame ` +
				"already uses it, and a blit cannot join the frame inside a pass",
		);
	}
	beginFrame();
	return commandBuffer;
}

export function blitIntoTexture(
	commands: Ptr<MtlCommandBufferImpl>,
	source: TexelSource,
	index: int32,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const volume = textureRecords.slots[index].volume;
	const images = volume ? 1 : size.depthOrArrayLayers;
	for (let i = 0; i < images; i++) {
		mtlBlitBufferToTexture(
			commands,
			source.buffer,
			source.offset + source.bytesPerImage * (i as int64),
			source.bytesPerRow,
			volume ? source.bytesPerImage as int32 : 0,
			size.width,
			size.height,
			volume ? size.depthOrArrayLayers : 1,
			textures[index].native,
			volume ? 0 : destination.origin.z + i,
			destination.mipLevel,
			destination.origin.x,
			destination.origin.y,
			volume ? destination.origin.z : 0,
		);
	}
}

function textureCopyPitch(
	texture: TextureRecord,
	info: FormatInfo,
	bytes: int64,
	destination: GPUTexelCopyTextureInfo,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): int32 {
	if (!has(texture.usage, GPUTextureUsage.COPY_DST as int32)) {
		stop(`writeTexture on GPUTexture ${texture.id}, created without COPY_DST`);
	}
	if (texture.sampleCount != 1) {
		stop(`writeTexture on GPUTexture ${texture.id}, which is multisampled`);
	}
	const mip = destination.mipLevel;
	const depth = texture.volume && mip >= 0 && mip < texture.mipLevels
		? Math.max(1, texture.layers >> mip)
		: texture.layers;
	return checkedTexelWritePitch(
		texture.width,
		texture.height,
		texture.mipLevels,
		depth,
		info.blockBytes,
		info.blockSide,
		bytes,
		destination,
		layout,
		size,
	);
}

function viewTypeOf(dimension: string, sampleCount: int32): MTLTextureType {
	return match (dimension) {
		"2d" => sampleCount > 1 ? MTLTextureType.TwoDMultisample : MTLTextureType.TwoD,
		"2d-array" => MTLTextureType.TwoDArray,
		"cube" => MTLTextureType.Cube,
		"cube-array" => MTLTextureType.CubeArray,
		"3d" => MTLTextureType.ThreeD,
		_ => stopOnMember("GPUTextureViewDescriptor.dimension", dimension),
	};
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void {
	const texture = textureRecords.record(view.texture);
	const viewType = viewTypeOf(view.dimension, texture.sampleCount);
	const direct = viewType == texture.naturalType() &&
		view.baseMip == 0 &&
		view.mipCount == texture.mipLevels &&
		view.baseLayer == 0 &&
		(texture.volume || view.layerCount == texture.layers);
	put(views, view.id, {
		viewType: viewType,
		direct: direct,
		native: NO_TEXTURE,
		swapchainTexture: NO_TEXTURE,
		swapchainResolve: NO_TEXTURE,
	});
}

export function destroyView(view: GPUTextureView): void {
	const index = viewRecords.slotIndex(view.id);
	if (views[index].native != null) { mtlReleaseTexture(views[index].native); }
	vacate(views, view.id);
}

@inline export function attachmentNative(v: int32): Ptr<MtlTextureImpl> {
	if (viewRecords.slots[v].swapchain) { return views[v].swapchainTexture; }
	return useTexture(textureRecords.slotIndex(viewRecords.slots[v].texture));
}

@inline export function viewNative(v: int32): Ptr<MtlTextureImpl> {
	const base = attachmentNative(v);
	if (viewRecords.slots[v].swapchain || views[v].direct) { return base; }
	if (views[v].native == null) {
		views[v].native = newView(base, views[v].viewType, viewRecords.slots[v]);
	}
	return views[v].native;
}

function newView(
	base: Ptr<MtlTextureImpl>,
	viewType: MTLTextureType,
	view: ViewRecord,
): Ptr<MtlTextureImpl> {
	const format = textureRecords.record(view.texture).format;
	const native = mtlNewTextureView(
		base,
		formatInfo(format, "texture format").pixel as int32,
		viewType as int32,
		view.baseMip,
		view.mipCount,
		view.baseLayer,
		viewType == MTLTextureType.ThreeD ? 1 : view.layerCount,
	);
	if (native == null) {
		stop(`newTextureViewWithPixelFormat failed for GPUTexture ${view.texture}`);
	}
	return native;
}
