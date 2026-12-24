import { GPUTextureFormat } from "../../webgpu/types.ms";
import { stop } from "../stop";

// Default is the swapchain's own format, for pipelines drawn to the screen. The ordinals are
// door.h's DOOR_PIXEL_FORMAT_*.
export enum PixelFormat {
	None,
	Default,
	Rgba8,
	Depth,
	Bgra8,
	DepthStencil,
	Rgba16f,
	R8,
	Rgba32f,
	Rgba32ui,
	R16f,
	R32f,
	Rg16f,
	Rg32f,
	Rgb10a2,
	Rg11b10,
	Bc1,
	Bc3,
	Bc4,
	Bc5,
	Bc7,
	Etc2Rgb8,
	Etc2Rgba8,
	EacR11,
	EacRg11,
	Astc4x4,
}

export function isDepthFormat(format: PixelFormat): boolean {
	return format == PixelFormat.Depth || format == PixelFormat.DepthStencil;
}

export function textureFormatOf(format: PixelFormat): GPUTextureFormat {
	if (format == PixelFormat.Rgba8) { return "rgba8unorm"; }
	if (format == PixelFormat.Depth) { return "depth32float"; }
	if (format == PixelFormat.Bgra8) { return "bgra8unorm"; }
	if (format == PixelFormat.DepthStencil) { return "depth24plus-stencil8"; }
	if (format == PixelFormat.Rgba16f) { return "rgba16float"; }
	if (format == PixelFormat.R8) { return "r8unorm"; }
	if (format == PixelFormat.Rgba32f) { return "rgba32float"; }
	if (format == PixelFormat.Rgba32ui) { return "rgba32uint"; }
	if (format == PixelFormat.R16f) { return "r16float"; }
	if (format == PixelFormat.R32f) { return "r32float"; }
	if (format == PixelFormat.Rg16f) { return "rg16float"; }
	if (format == PixelFormat.Rg32f) { return "rg32float"; }
	if (format == PixelFormat.Rgb10a2) { return "rgb10a2unorm"; }
	if (format == PixelFormat.Rg11b10) { return "rg11b10ufloat"; }
	if (format == PixelFormat.Bc1) { return "bc1-rgba-unorm"; }
	if (format == PixelFormat.Bc3) { return "bc3-rgba-unorm"; }
	if (format == PixelFormat.Bc4) { return "bc4-r-unorm"; }
	if (format == PixelFormat.Bc5) { return "bc5-rg-unorm"; }
	if (format == PixelFormat.Bc7) { return "bc7-rgba-unorm"; }
	if (format == PixelFormat.Etc2Rgb8) { return "etc2-rgb8unorm"; }
	if (format == PixelFormat.Etc2Rgba8) { return "etc2-rgba8unorm"; }
	if (format == PixelFormat.EacR11) { return "eac-r11unorm"; }
	if (format == PixelFormat.EacRg11) { return "eac-rg11unorm"; }
	if (format == PixelFormat.Astc4x4) { return "astc-4x4-unorm"; }
	stop("PixelFormat " + format.toString() + " names no texture format");
}

export function pixelFormatOf(format: GPUTextureFormat | null, role: string): PixelFormat {
	if (format == null) { return PixelFormat.None; }
	return match (format) {
		"rgba8unorm" => PixelFormat.Rgba8,
		"depth32float" => PixelFormat.Depth,
		"bgra8unorm" => PixelFormat.Bgra8,
		"depth24plus-stencil8" => PixelFormat.DepthStencil,
		"rgba16float" => PixelFormat.Rgba16f,
		_ => {
			stop("the environment's default " + role + " is " + format +
				", which PixelFormat does not name");
		},
	};
}

test "the pixel formats stay the numbers the C layers use" {
	assert (PixelFormat.None as int32) == 0;
	assert (PixelFormat.Rgba8 as int32) == 2;
	assert (PixelFormat.Depth as int32) == 3;
	assert (PixelFormat.Bgra8 as int32) == 4;
	assert (PixelFormat.DepthStencil as int32) == 5;
	assert (PixelFormat.R8 as int32) == 7;
}
