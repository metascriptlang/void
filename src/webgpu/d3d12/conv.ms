import * as dxgi from "./dxgiFormat.ms";
import { GPUCompareFunction, GPUTextureFormat, textureFormatFacts } from "../types.ms";

@include("d3d12.h");
export extern const COMPARISON_NEVER: int32 from "D3D12_COMPARISON_FUNC_NEVER";
export extern const COMPARISON_ALWAYS: int32 from "D3D12_COMPARISON_FUNC_ALWAYS";
extern const D3D12_COMPARISON_FUNC_LESS: int32;
extern const D3D12_COMPARISON_FUNC_EQUAL: int32;
extern const D3D12_COMPARISON_FUNC_LESS_EQUAL: int32;
extern const D3D12_COMPARISON_FUNC_GREATER: int32;
extern const D3D12_COMPARISON_FUNC_NOT_EQUAL: int32;
extern const D3D12_COMPARISON_FUNC_GREATER_EQUAL: int32;
export function compareFunction(compare: GPUCompareFunction): int32 {
	return match (compare) {
		"never" => COMPARISON_NEVER,
		"less" => D3D12_COMPARISON_FUNC_LESS,
		"equal" => D3D12_COMPARISON_FUNC_EQUAL,
		"less-equal" => D3D12_COMPARISON_FUNC_LESS_EQUAL,
		"greater" => D3D12_COMPARISON_FUNC_GREATER,
		"not-equal" => D3D12_COMPARISON_FUNC_NOT_EQUAL,
		"greater-equal" => D3D12_COMPARISON_FUNC_GREATER_EQUAL,
		"always" => COMPARISON_ALWAYS,
	};
}

export struct FormatInfo {
	texture: int32;
	shaderResource: int32;
	renderTarget: int32;
	depthStencil: int32;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

struct DxgiFormats {
	texture: int32;
	shaderResource: int32;
	renderTarget: int32;
	depthStencil: int32;
}

function dxgiColor(format: int32): DxgiFormats {
	return {
		texture: format,
		shaderResource: format,
		renderTarget: format,
		depthStencil: dxgi.UNKNOWN,
	};
}

function dxgiSrgb(typeless: int32, format: int32): DxgiFormats {
	return {
		texture: typeless,
		shaderResource: format,
		renderTarget: format,
		depthStencil: dxgi.UNKNOWN,
	};
}

// D3D12 samples no ETC2, EAC or ASTC, and reports neither feature.
const NO_DXGI: DxgiFormats = dxgiColor(dxgi.UNKNOWN);

function dxgiFormats(format: GPUTextureFormat): DxgiFormats {
	return match (format) {
		"r8unorm" => dxgiColor(dxgi.R8_UNORM),
		"rg8unorm" => dxgiColor(dxgi.R8G8_UNORM),
		"rgba8unorm" => dxgiColor(dxgi.R8G8B8A8_UNORM),
		"rgba8unorm-srgb" => dxgiSrgb(dxgi.R8G8B8A8_TYPELESS, dxgi.R8G8B8A8_UNORM_SRGB),
		"bgra8unorm" => dxgiColor(dxgi.B8G8R8A8_UNORM),
		"bgra8unorm-srgb" => dxgiSrgb(dxgi.B8G8R8A8_TYPELESS, dxgi.B8G8R8A8_UNORM_SRGB),
		"rgba8uint" => dxgiColor(dxgi.R8G8B8A8_UINT),
		"rgba8sint" => dxgiColor(dxgi.R8G8B8A8_SINT),
		"r16float" => dxgiColor(dxgi.R16_FLOAT),
		"rg16float" => dxgiColor(dxgi.R16G16_FLOAT),
		"rgba16float" => dxgiColor(dxgi.R16G16B16A16_FLOAT),
		"rgba16uint" => dxgiColor(dxgi.R16G16B16A16_UINT),
		"r32float" => dxgiColor(dxgi.R32_FLOAT),
		"rg32float" => dxgiColor(dxgi.R32G32_FLOAT),
		"rgba32float" => dxgiColor(dxgi.R32G32B32A32_FLOAT),
		"rgba32uint" => dxgiColor(dxgi.R32G32B32A32_UINT),
		"r32uint" => dxgiColor(dxgi.R32_UINT),
		"rgb10a2unorm" => dxgiColor(dxgi.R10G10B10A2_UNORM),
		"rg11b10ufloat" => dxgiColor(dxgi.R11G11B10_FLOAT),
		"depth16unorm" => ({
			texture: dxgi.R16_TYPELESS,
			shaderResource: dxgi.R16_UNORM,
			renderTarget: dxgi.R16_UNORM,
			depthStencil: dxgi.D16_UNORM,
		}),
		"depth32float" => ({
			texture: dxgi.R32_TYPELESS,
			shaderResource: dxgi.R32_FLOAT,
			renderTarget: dxgi.R32_FLOAT,
			depthStencil: dxgi.D32_FLOAT,
		}),
		"depth24plus-stencil8" => ({
			texture: dxgi.R32G8X24_TYPELESS,
			shaderResource: dxgi.R32_FLOAT_X8X24_TYPELESS,
			renderTarget: dxgi.R32_FLOAT_X8X24_TYPELESS,
			depthStencil: dxgi.D32_FLOAT_S8X24_UINT,
		}),
		"bc1-rgba-unorm" => dxgiColor(dxgi.BC1_UNORM),
		"bc3-rgba-unorm" => dxgiColor(dxgi.BC3_UNORM),
		"bc4-r-unorm" => dxgiColor(dxgi.BC4_UNORM),
		"bc5-rg-unorm" => dxgiColor(dxgi.BC5_UNORM),
		"bc7-rgba-unorm" => dxgiColor(dxgi.BC7_UNORM),
		"etc2-rgb8unorm" | "etc2-rgba8unorm" | "eac-r11unorm" | "eac-rg11unorm" |
			"astc-4x4-unorm" => NO_DXGI,
	};
}

export function formatInfo(format: GPUTextureFormat): FormatInfo {
	const facts = textureFormatFacts(format);
	const native = dxgiFormats(format);
	return {
		texture: native.texture,
		shaderResource: native.shaderResource,
		renderTarget: native.renderTarget,
		depthStencil: native.depthStencil,
		blockBytes: facts.blockBytes,
		blockSide: facts.blockSide,
		depth: facts.depth,
		stencil: facts.stencil,
	};
}

export function copyableFormat(info: FormatInfo): int32 {
	return info.depth ? info.depthStencil : info.shaderResource;
}

@inline export function has(flags: int32, flag: int32): boolean { return (flags & flag) != 0; }
