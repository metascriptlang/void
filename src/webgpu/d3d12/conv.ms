import * as dxgi from "./dxgiFormat.ms";
import {
	FORMAT_COUNT,
	GPUTextureFormat,
	compareNative,
	nativeAt,
	textureFormatFacts,
} from "../types.ms";

export const COMPARISON_NEVER: int32 = 1;
export const COMPARISON_ALWAYS: int32 = 8;
const COMPARE_FUNCTIONS: int32[] = [1, 2, 3, 4, 5, 6, 7, 8];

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

const DXGI_FORMATS: DxgiFormats[] = [
	dxgiColor(dxgi.R8_UNORM),
	dxgiColor(dxgi.R8G8_UNORM),
	dxgiColor(dxgi.R8G8B8A8_UNORM),
	dxgiSrgb(dxgi.R8G8B8A8_TYPELESS, dxgi.R8G8B8A8_UNORM_SRGB),
	dxgiColor(dxgi.B8G8R8A8_UNORM),
	dxgiSrgb(dxgi.B8G8R8A8_TYPELESS, dxgi.B8G8R8A8_UNORM_SRGB),
	dxgiColor(dxgi.R8G8B8A8_UINT),
	dxgiColor(dxgi.R8G8B8A8_SINT),
	dxgiColor(dxgi.R16_FLOAT),
	dxgiColor(dxgi.R16G16_FLOAT),
	dxgiColor(dxgi.R16G16B16A16_FLOAT),
	dxgiColor(dxgi.R16G16B16A16_UINT),
	dxgiColor(dxgi.R32_FLOAT),
	dxgiColor(dxgi.R32G32_FLOAT),
	dxgiColor(dxgi.R32G32B32A32_FLOAT),
	dxgiColor(dxgi.R32G32B32A32_UINT),
	dxgiColor(dxgi.R32_UINT),
	dxgiColor(dxgi.R10G10B10A2_UNORM),
	dxgiColor(dxgi.R11G11B10_FLOAT),
	{
		texture: dxgi.R16_TYPELESS,
		shaderResource: dxgi.R16_UNORM,
		renderTarget: dxgi.R16_UNORM,
		depthStencil: dxgi.D16_UNORM,
	},
	{
		texture: dxgi.R32_TYPELESS,
		shaderResource: dxgi.R32_FLOAT,
		renderTarget: dxgi.R32_FLOAT,
		depthStencil: dxgi.D32_FLOAT,
	},
	{
		texture: dxgi.R32G8X24_TYPELESS,
		shaderResource: dxgi.R32_FLOAT_X8X24_TYPELESS,
		renderTarget: dxgi.R32_FLOAT_X8X24_TYPELESS,
		depthStencil: dxgi.D32_FLOAT_S8X24_UINT,
	},
	dxgiColor(dxgi.BC1_UNORM),
	dxgiColor(dxgi.BC3_UNORM),
	dxgiColor(dxgi.BC4_UNORM),
	dxgiColor(dxgi.BC5_UNORM),
	dxgiColor(dxgi.BC7_UNORM),
	NO_DXGI,
	NO_DXGI,
	NO_DXGI,
	NO_DXGI,
	NO_DXGI,
];

export function formatInfo(format: GPUTextureFormat, member: string): FormatInfo {
	const facts = textureFormatFacts(format, member, "d3d12");
	const native = nativeAt(DXGI_FORMATS, FORMAT_COUNT, facts.index, "d3d12", "DXGI format");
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

export function compareFunction(compare: string | null, member: string): int32 {
	return compareNative(COMPARE_FUNCTIONS, compare, member, "d3d12");
}

@inline export function has(flags: int32, flag: int32): boolean { return (flags & flag) != 0; }
