import {
	ASPECT_COLOR,
	ASPECT_DEPTH,
	ASPECT_STENCIL,
	FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT,
} from "../constants";
import { GPUTextureFormat, GPUTextureViewDimension, textureFormatFacts } from "../../types.ms";

@include("vulkan/vulkan_core.h");
extern const VK_FORMAT_R8_UNORM: int32;
extern const VK_FORMAT_R8G8_UNORM: int32;
extern const VK_FORMAT_R8G8B8A8_UNORM: int32;
extern const VK_FORMAT_R8G8B8A8_SRGB: int32;
extern const VK_FORMAT_B8G8R8A8_UNORM: int32;
extern const VK_FORMAT_B8G8R8A8_SRGB: int32;
extern const VK_FORMAT_R8G8B8A8_UINT: int32;
extern const VK_FORMAT_R8G8B8A8_SINT: int32;
extern const VK_FORMAT_R16_SFLOAT: int32;
extern const VK_FORMAT_R16G16_SFLOAT: int32;
extern const VK_FORMAT_R16G16B16A16_SFLOAT: int32;
extern const VK_FORMAT_R16G16B16A16_UINT: int32;
extern const VK_FORMAT_R32_SFLOAT: int32;
extern const VK_FORMAT_R32G32_SFLOAT: int32;
extern const VK_FORMAT_R32G32B32A32_SFLOAT: int32;
extern const VK_FORMAT_R32G32B32A32_UINT: int32;
extern const VK_FORMAT_R32_UINT: int32;
extern const VK_FORMAT_A2B10G10R10_UNORM_PACK32: int32;
extern const VK_FORMAT_B10G11R11_UFLOAT_PACK32: int32;
extern const VK_FORMAT_D16_UNORM: int32;
extern const VK_FORMAT_D32_SFLOAT: int32;
extern const VK_FORMAT_BC1_RGBA_UNORM_BLOCK: int32;
extern const VK_FORMAT_BC3_UNORM_BLOCK: int32;
extern const VK_FORMAT_BC4_UNORM_BLOCK: int32;
extern const VK_FORMAT_BC5_UNORM_BLOCK: int32;
extern const VK_FORMAT_BC7_UNORM_BLOCK: int32;
extern const VK_FORMAT_ETC2_R8G8B8_UNORM_BLOCK: int32;
extern const VK_FORMAT_ETC2_R8G8B8A8_UNORM_BLOCK: int32;
extern const VK_FORMAT_EAC_R11_UNORM_BLOCK: int32;
extern const VK_FORMAT_EAC_R11G11_UNORM_BLOCK: int32;
extern const VK_FORMAT_ASTC_4x4_UNORM_BLOCK: int32;
extern const VK_FORMAT_D24_UNORM_S8_UINT: int32;
extern const VK_FORMAT_D32_SFLOAT_S8_UINT: int32;
extern const VK_IMAGE_VIEW_TYPE_2D: int32;
extern const VK_IMAGE_VIEW_TYPE_3D: int32;
extern const VK_IMAGE_VIEW_TYPE_CUBE: int32;
extern const VK_IMAGE_VIEW_TYPE_2D_ARRAY: int32;
extern const VK_IMAGE_VIEW_TYPE_CUBE_ARRAY: int32;

export struct FormatInfo {
	native: int32;
	texelBytes: int32;
	blockSide: int32;
	aspect: uint32;
	depth: boolean;
}

export function depthStencilNative(d24s8Features: uint32): int32 {
	return (d24s8Features & FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT) != 0
		? VK_FORMAT_D24_UNORM_S8_UINT
		: VK_FORMAT_D32_SFLOAT_S8_UINT;
}

export function d24s8Format(): int32 { return VK_FORMAT_D24_UNORM_S8_UINT; }

function nativeFormat(format: GPUTextureFormat, depthStencil: int32): int32 {
	return match (format) {
		"r8unorm" => VK_FORMAT_R8_UNORM,
		"rg8unorm" => VK_FORMAT_R8G8_UNORM,
		"rgba8unorm" => VK_FORMAT_R8G8B8A8_UNORM,
		"rgba8unorm-srgb" => VK_FORMAT_R8G8B8A8_SRGB,
		"bgra8unorm" => VK_FORMAT_B8G8R8A8_UNORM,
		"bgra8unorm-srgb" => VK_FORMAT_B8G8R8A8_SRGB,
		"rgba8uint" => VK_FORMAT_R8G8B8A8_UINT,
		"rgba8sint" => VK_FORMAT_R8G8B8A8_SINT,
		"r16float" => VK_FORMAT_R16_SFLOAT,
		"rg16float" => VK_FORMAT_R16G16_SFLOAT,
		"rgba16float" => VK_FORMAT_R16G16B16A16_SFLOAT,
		"rgba16uint" => VK_FORMAT_R16G16B16A16_UINT,
		"r32float" => VK_FORMAT_R32_SFLOAT,
		"rg32float" => VK_FORMAT_R32G32_SFLOAT,
		"rgba32float" => VK_FORMAT_R32G32B32A32_SFLOAT,
		"rgba32uint" => VK_FORMAT_R32G32B32A32_UINT,
		"r32uint" => VK_FORMAT_R32_UINT,
		"rgb10a2unorm" => VK_FORMAT_A2B10G10R10_UNORM_PACK32,
		"rg11b10ufloat" => VK_FORMAT_B10G11R11_UFLOAT_PACK32,
		"depth16unorm" => VK_FORMAT_D16_UNORM,
		"depth32float" => VK_FORMAT_D32_SFLOAT,
		"depth24plus-stencil8" => depthStencil,
		"bc1-rgba-unorm" => VK_FORMAT_BC1_RGBA_UNORM_BLOCK,
		"bc3-rgba-unorm" => VK_FORMAT_BC3_UNORM_BLOCK,
		"bc4-r-unorm" => VK_FORMAT_BC4_UNORM_BLOCK,
		"bc5-rg-unorm" => VK_FORMAT_BC5_UNORM_BLOCK,
		"bc7-rgba-unorm" => VK_FORMAT_BC7_UNORM_BLOCK,
		"etc2-rgb8unorm" => VK_FORMAT_ETC2_R8G8B8_UNORM_BLOCK,
		"etc2-rgba8unorm" => VK_FORMAT_ETC2_R8G8B8A8_UNORM_BLOCK,
		"eac-r11unorm" => VK_FORMAT_EAC_R11_UNORM_BLOCK,
		"eac-rg11unorm" => VK_FORMAT_EAC_R11G11_UNORM_BLOCK,
		"astc-4x4-unorm" => VK_FORMAT_ASTC_4x4_UNORM_BLOCK,
	};
}

export function formatInfo(format: GPUTextureFormat, depthStencil: int32): FormatInfo {
	const facts = textureFormatFacts(format);
	const depthAspect = facts.stencil ? ASPECT_DEPTH | ASPECT_STENCIL : ASPECT_DEPTH;
	return {
		native: nativeFormat(format, depthStencil),
		texelBytes: facts.stencil ? 0 : facts.blockBytes,
		blockSide: facts.blockSide,
		aspect: facts.depth ? depthAspect : ASPECT_COLOR,
		depth: facts.depth,
	};
}

export function rowLength(bytesPerRow: int32, texelBytes: int32): uint32 {
	return (bytesPerRow / texelBytes) as uint32;
}

export function cubeCompatible(
	volume: boolean,
	width: int32,
	height: int32,
	layers: int32,
	samples: int32,
): boolean {
	return !volume && width == height && layers >= 6 && samples == 1;
}

export function viewType(dimension: GPUTextureViewDimension): int32 {
	return match (dimension) {
		"2d" => VK_IMAGE_VIEW_TYPE_2D,
		"2d-array" => VK_IMAGE_VIEW_TYPE_2D_ARRAY,
		"cube" => VK_IMAGE_VIEW_TYPE_CUBE,
		"cube-array" => VK_IMAGE_VIEW_TYPE_CUBE_ARRAY,
		"3d" => VK_IMAGE_VIEW_TYPE_3D,
	};
}
