import {
	copyBufferToBuffer,
	copyTextureToBuffer,
	createBuffer,
	destroy,
	format,
	getMappedRange,
	isAlive,
	mapAsync,
	mapState,
	size,
	unmap,
} from "../../webgpu/device.ms";
import { GPUBuffer, GPUBufferUsage, GPUMapMode, GPUTexture } from "../../webgpu/types.ms";
import { stop } from "../stop";
import { device } from "./device";
import { frameEncoder, submitCommands } from "./frame";
import { texture2dSize } from "./images";
import { stopOnOpenPass } from "./openPass";
import { texelBytes } from "./textureBytes";
import { BufferId, ImageId } from "../handles";

const READBACK_ROW_ALIGNMENT = 256;

function stagingOf(label: string, size: int64): GPUBuffer {
	return device.createBuffer({
		label,
		size,
		usage: (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
}

// Packs the mapped rows of `staging`, `bytesPerRow` apart, into `out` and lets the buffer go.
function packRows(
	staging: GPUBuffer, rows: int32, rowBytes: int64, bytesPerRow: int64, out: Span<uint8>,
): void {
	const mapped = staging.getMappedRange(0, 0);
	for (let row = 0; row < rows; row++) {
		const from = (row as int64) * bytesPerRow;
		const to = (row as int64) * rowBytes;
		for (let byte: int64 = 0; byte < rowBytes; byte++) { out[to + byte] = mapped[from + byte]; }
	}
	staging.unmap();
	staging.destroy();
}

// Submits the copy into `staging` with the frame's commands, so earlier passes have run, and waits.
function takeRows(
	staging: GPUBuffer, rows: int32, rowBytes: int64, bytesPerRow: int64, out: Span<uint8>,
): void {
	submitCommands();
	staging.mapAsync(GPUMapMode.READ as int32, 0, 0);
	if (staging.mapState() != "mapped") {
		stop("a read that waits, which a browser's WebGPU cannot; " +
			"doorStartRead starts one and doorFinishRead gives it in a later frame");
	}
	packRows(staging, rows, rowBytes, bytesPerRow, out);
}

function alignedRow(rowBytes: int64): int64 {
	const alignment = READBACK_ROW_ALIGNMENT as int64;
	return (rowBytes + alignment - 1) / alignment * alignment;
}

function copyRows(
	texture: GPUTexture, x: int32, y: int32, width: int32, height: int32, bytesPerRow: int64,
): GPUBuffer {
	const staging = stagingOf("readTexture", bytesPerRow * (height as int64));
	frameEncoder().copyTextureToBuffer(
		{ texture, mipLevel: 0, origin: { x, y, z: 0 } },
		{ buffer: staging, offset: 0, bytesPerRow: bytesPerRow as int32, rowsPerImage: height },
		texture2dSize(width, height),
	);
	return staging;
}

// The rows of a w x h rectangle at (x, y) of mip 0, layer 0, tightly packed, top row first, in the
// texture's own texels.
function readTexelRows(
	texture: GPUTexture,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
	texel: int32,
	out: Span<uint8>,
): void {
	const rowBytes = (width as int64) * (texel as int64);
	const bytesPerRow = alignedRow(rowBytes);
	const staging = copyRows(texture, x, y, width, height, bytesPerRow);
	takeRows(staging, height, rowBytes, bytesPerRow, out);
}

function liveTexture(call: string, image: ImageId): GPUTexture {
	const texture: GPUTexture = { id: image };
	if (!texture.isAlive()) { stop(`${call} of image ${image}, which is not alive`); }
	return texture;
}

function redFirst(texels: Span<uint8>): void {
	for (let at = 0; at < texels.length; at += 4) {
		const blue = texels[at];
		texels[at] = texels[at + 2];
		texels[at + 2] = blue;
	}
}

// Tightly packed RGBA8 rows, top row first, of a w x h rectangle at (x, y) of an RGBA8 or BGRA8
// texture. 0 when `out` is not exactly w * h * 4 bytes.
export function readTexture(
	texture: GPUTexture,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
	out: Span<uint8>,
): int32 {
	stopOnOpenPass("readTexture");
	const expectedBytes = (width as int64) * (height as int64) * 4;
	if (width <= 0 || height <= 0 || (out.length as int64) != expectedBytes) { return 0; }
	const format = texture.format();
	if (format != "rgba8unorm" && format != "bgra8unorm") {
		stop(`readTexture of ${format}, which is neither rgba8unorm nor bgra8unorm`);
	}
	readTexelRows(texture, x, y, width, height, 4, out);
	if (format == "bgra8unorm") { redFirst(out); }
	return 1;
}

export enum ReadState { Pending, Done, Failed }

// A read of a texture under way: the copy is submitted, its bytes are asked for.
export struct TextureRead {
	staging: GPUBuffer;
	width: int32;
	height: int32;
	blueFirst: boolean;
}

// Starts reading the RGBA8 of a w x h rectangle at (x, y) of an RGBA8 or BGRA8 texture, as its
// passes so far left it, without waiting for the GPU where the backend can. Bevy's readback works so
// (bevy_render/src/gpu_readback.rs @451aa55b1): copy, map, and look again each frame.
export function doorStartRead(
	image: ImageId, x: int32, y: int32, width: int32, height: int32,
): TextureRead {
	const texture = liveTexture("startRead", image);
	stopOnOpenPass("startRead");
	if (width <= 0 || height <= 0) { stop(`startRead of ${width} x ${height} texels`); }
	const format = texture.format();
	if (format != "rgba8unorm" && format != "bgra8unorm") {
		stop(`startRead of ${format}, which is neither rgba8unorm nor bgra8unorm`);
	}
	const bytesPerRow = alignedRow((width as int64) * 4);
	const staging = copyRows(texture, x, y, width, height, bytesPerRow);
	submitCommands();
	staging.mapAsync(GPUMapMode.READ as int32, 0, 0);
	return { staging, width, height, blueFirst: format == "bgra8unorm" };
}

// Fills `out`, w * h * 4 bytes, top row first, once the read is Done. In a browser that is a later
// frame than doorStartRead's; elsewhere the first call. Failed when the device was lost meanwhile.
// A read that is Done or Failed is over and is not asked again.
export function doorFinishRead(read: TextureRead, out: Span<uint8>): ReadState {
	const rowBytes = (read.width as int64) * 4;
	const bytes = rowBytes * (read.height as int64);
	if ((out.length as int64) != bytes) {
		stop(`finishRead into ${out.length} bytes; ${read.width} x ${read.height} texels are ${bytes}`);
	}
	if (!read.staging.isAlive()) { return ReadState.Failed; }
	const state = read.staging.mapState();
	if (state == "pending") { return ReadState.Pending; }
	if (state == "unmapped") {
		read.staging.destroy();
		return ReadState.Failed;
	}
	packRows(read.staging, read.height, rowBytes, alignedRow(rowBytes), out);
	if (read.blueFirst) { redFirst(out); }
	return ReadState.Done;
}

// The rectangle's texels as the texture stores them, for a float or other colour format
// (doorReadTexture swizzles to RGBA8 and takes only RGBA8 and BGRA8). 0 when `out` is not exactly
// w * h * texelBytes(format) bytes.
export function doorReadTextureTexels(
	image: ImageId, x: int32, y: int32, width: int32, height: int32, out: Span<uint8>,
): int32 {
	const texture = liveTexture("readTextureTexels", image);
	stopOnOpenPass("readTextureTexels");
	const format = texture.format();
	if (format == "depth32float" || format == "depth24plus-stencil8") {
		stop(`readTextureTexels of ${format}, a depth format`);
	}
	const texel = texelBytes(format) as int32;
	const expectedBytes = (width as int64) * (height as int64) * (texel as int64);
	if (width <= 0 || height <= 0 || (out.length as int64) != expectedBytes) { return 0; }
	readTexelRows(texture, x, y, width, height, texel, out);
	return 1;
}

export function doorReadTexture(
	image: ImageId,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
	out: Span<uint8>,
): int32 {
	return readTexture(liveTexture("readTexture", image), x, y, width, height, out);
}

// The bytes of a buffer that copies out (a storage buffer), all of them; 0 when `out` is not its
// size. The copy rides the frame's encoder and submits it, so earlier passes have run.
export function doorReadBuffer(id: BufferId, out: Span<uint8>): int32 {
	stopOnOpenPass("readBuffer");
	const buffer: GPUBuffer = { id };
	if (!buffer.isAlive()) { stop(`readBuffer of buffer ${id}, which is not alive`); }
	const size = buffer.size();
	if ((out.length as int64) != size) { return 0; }
	const staging = stagingOf("readBuffer", size);
	frameEncoder().copyBufferToBuffer(buffer, 0, staging, 0, size);
	takeRows(staging, 1, size, size, out);
	return 1;
}
