import {
	copyBufferToBuffer,
	copyTextureToBuffer,
	createBuffer,
	destroy,
	format,
	getMappedRange,
	isAlive,
	mapAsync,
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

const READBACK_ROW_ALIGNMENT = 256;

// The rows of a w x h rectangle at (x, y) of mip 0, layer 0, tightly packed, top row first, in the
// texture's own texels. The copy rides the frame's encoder and submits it, so earlier passes have run.
function readTexelRows(
	texture: GPUTexture, x: int32, y: int32, width: int32, height: int32, texel: int32, out: Span<uint8>,
): void {
	const rowBytes = width * texel;
	const bytesPerRow = (rowBytes + READBACK_ROW_ALIGNMENT - 1) & ~(READBACK_ROW_ALIGNMENT - 1);
	const staging = device.createBuffer({
		label: "readTexture",
		size: (bytesPerRow as int64) * (height as int64),
		usage: (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	frameEncoder().copyTextureToBuffer(
		{ texture, mipLevel: 0, origin: { x, y, z: 0 } },
		{ buffer: staging, offset: 0, bytesPerRow, rowsPerImage: height },
		texture2dSize(width, height),
	);
	submitCommands();
	staging.mapAsync(GPUMapMode.READ as int32, 0, 0);
	const mapped = staging.getMappedRange(0, 0);
	for (let row = 0; row < height; row++) {
		for (let byte = 0; byte < rowBytes; byte++) { out[row * rowBytes + byte] = mapped[row * bytesPerRow + byte]; }
	}
	staging.unmap();
	staging.destroy();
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
		stop("readTexture of " + format + ", which is neither rgba8unorm nor bgra8unorm");
	}
	readTexelRows(texture, x, y, width, height, 4, out);
	if (format == "bgra8unorm") {
		for (let at = 0; at < out.length; at += 4) {
			const blue = out[at];
			out[at] = out[at + 2];
			out[at + 2] = blue;
		}
	}
	return 1;
}

// The rectangle's texels as the texture stores them, for a float or other colour format
// (doorReadTexture swizzles to RGBA8 and takes only RGBA8 and BGRA8). 0 when `out` is not exactly
// w * h * texelBytes(format) bytes.
export function doorReadTextureTexels(
	image: uint32, x: int32, y: int32, width: int32, height: int32, out: Span<uint8>,
): int32 {
	const texture: GPUTexture = { id: image };
	if (!texture.isAlive()) {
		stop("readTextureTexels of image " + String(image) + ", which is not alive");
	}
	stopOnOpenPass("readTextureTexels");
	const format = texture.format();
	if (format == "depth32float" || format == "depth24plus-stencil8") {
		stop("readTextureTexels of " + format + ", a depth format");
	}
	const texel = texelBytes(format) as int32;
	if (width <= 0 || height <= 0 || (out.length as int64) != (width as int64) * (height as int64) * (texel as int64)) {
		return 0;
	}
	readTexelRows(texture, x, y, width, height, texel, out);
	return 1;
}

export function doorReadTexture(
	image: uint32,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
	out: Span<uint8>,
): int32 {
	const texture: GPUTexture = { id: image };
	if (!texture.isAlive()) {
		stop("readTexture of image " + String(image) + ", which is not alive");
	}
	return readTexture(texture, x, y, width, height, out);
}

// The bytes of a buffer that copies out (a storage buffer), all of them; 0 when `out` is not its
// size. The copy rides the frame's encoder and submits it, so earlier passes have run.
export function doorReadBuffer(id: uint32, out: Span<uint8>): int32 {
	stopOnOpenPass("readBuffer");
	const buffer: GPUBuffer = { id };
	if (!buffer.isAlive()) { stop("readBuffer of buffer " + String(id) + ", which is not alive"); }
	const size = buffer.size();
	if ((out.length as int64) != size) { return 0; }
	const staging = device.createBuffer({
		label: "readBuffer",
		size,
		usage: (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	frameEncoder().copyBufferToBuffer(buffer, 0, staging, 0, size);
	submitCommands();
	staging.mapAsync(GPUMapMode.READ as int32, 0, 0);
	const mapped = staging.getMappedRange(0, 0);
	for (let i = 0; i < out.length; i++) { out[i] = mapped[i]; }
	staging.unmap();
	staging.destroy();
	return 1;
}
