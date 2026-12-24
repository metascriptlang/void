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
	return match (format) {
		PixelFormat.Rgba8 => "rgba8unorm",
		PixelFormat.Depth => "depth32float",
		PixelFormat.Bgra8 => "bgra8unorm",
		PixelFormat.DepthStencil => "depth24plus-stencil8",
		PixelFormat.Rgba16f => "rgba16float",
		PixelFormat.R8 => "r8unorm",
		PixelFormat.Rgba32f => "rgba32float",
		PixelFormat.Rgba32ui => "rgba32uint",
		PixelFormat.R16f => "r16float",
		PixelFormat.R32f => "r32float",
		PixelFormat.Rg16f => "rg16float",
		PixelFormat.Rg32f => "rg32float",
		PixelFormat.Rgb10a2 => "rgb10a2unorm",
		PixelFormat.Rg11b10 => "rg11b10ufloat",
		PixelFormat.Bc1 => "bc1-rgba-unorm",
		PixelFormat.Bc3 => "bc3-rgba-unorm",
		PixelFormat.Bc4 => "bc4-r-unorm",
		PixelFormat.Bc5 => "bc5-rg-unorm",
		PixelFormat.Bc7 => "bc7-rgba-unorm",
		PixelFormat.Etc2Rgb8 => "etc2-rgb8unorm",
		PixelFormat.Etc2Rgba8 => "etc2-rgba8unorm",
		PixelFormat.EacR11 => "eac-r11unorm",
		PixelFormat.EacRg11 => "eac-rg11unorm",
		PixelFormat.Astc4x4 => "astc-4x4-unorm",
		PixelFormat.None | PixelFormat.Default => {
			stop(`PixelFormat ${format.toString()} names no texture format`);
		},
	};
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
