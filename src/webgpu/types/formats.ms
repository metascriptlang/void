import {
	GPUFeatureName,
	GPUTextureFormat,
	GPUVertexBaseType,
	GPUVertexFormat,
} from "./names.ms";

export function vertexFormatSize(format: GPUVertexFormat): int32 {
	return match (format) {
		"uint8x2" | "sint8x2" | "unorm8x2" | "snorm8x2" => 2,
		"uint8x4" | "sint8x4" | "unorm8x4" | "snorm8x4" => 4,
		"uint16x2" | "sint16x2" | "unorm16x2" | "snorm16x2" | "float16x2" => 4,
		"uint16x4" | "sint16x4" | "unorm16x4" | "snorm16x4" | "float16x4" => 8,
		"float32" | "uint32" | "sint32" => 4,
		"float32x2" | "uint32x2" | "sint32x2" => 8,
		"float32x3" | "uint32x3" | "sint32x3" => 12,
		"float32x4" | "uint32x4" | "sint32x4" => 16,
	};
}

export function vertexFormatBaseType(format: GPUVertexFormat): GPUVertexBaseType {
	return match (format) {
		"uint8x2" | "uint8x4" | "uint16x2" | "uint16x4" | "uint32" | "uint32x2" | "uint32x3" |
			"uint32x4" => "uint" as GPUVertexBaseType,
		"sint8x2" | "sint8x4" | "sint16x2" | "sint16x4" | "sint32" | "sint32x2" | "sint32x3" |
			"sint32x4" => "sint" as GPUVertexBaseType,
		"unorm8x2" | "unorm8x4" | "snorm8x2" | "snorm8x4" | "unorm16x2" | "unorm16x4" |
			"snorm16x2" | "snorm16x4" | "float16x2" | "float16x4" | "float32" | "float32x2" |
			"float32x3" | "float32x4" => "float" as GPUVertexBaseType,
	};
}

// Dawn's TexelBlockInfo: `blockBytes` per block of `blockSide` x `blockSide` texels, 1 for a format
// that is not compressed.
export struct TextureFormatFacts {
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

function colorFacts(blockBytes: int32): TextureFormatFacts {
	return { blockBytes: blockBytes, blockSide: 1, depth: false, stencil: false };
}

function compressedFacts(blockBytes: int32): TextureFormatFacts {
	return { blockBytes: blockBytes, blockSide: 4, depth: false, stencil: false };
}

// The feature a compressed format needs, or null for a format that is not compressed.
export function compressionFeature(format: string): GPUFeatureName | null {
	if (format.startsWith("bc")) { return "texture-compression-bc"; }
	if (format.startsWith("etc2") || format.startsWith("eac")) {
		return "texture-compression-etc2";
	}
	return format.startsWith("astc") ? "texture-compression-astc" : null;
}

export function isCompressedFormat(format: string): boolean {
	return compressionFeature(format) != null;
}

export function textureFormatFacts(format: GPUTextureFormat): TextureFormatFacts {
	return match (format) {
		"r8unorm" => colorFacts(1),
		"rg8unorm" | "r16float" => colorFacts(2),
		"rgba8unorm" | "rgba8unorm-srgb" | "bgra8unorm" | "bgra8unorm-srgb" | "rgba8uint" |
			"rgba8sint" | "rg16float" | "r32float" | "r32uint" | "rgb10a2unorm" |
			"rg11b10ufloat" => colorFacts(4),
		"rgba16float" | "rgba16uint" | "rg32float" => colorFacts(8),
		"rgba32float" | "rgba32uint" => colorFacts(16),
		"depth16unorm" => ({ blockBytes: 2, blockSide: 1, depth: true, stencil: false }),
		"depth32float" => ({ blockBytes: 4, blockSide: 1, depth: true, stencil: false }),
		"depth24plus-stencil8" => ({ blockBytes: 8, blockSide: 1, depth: true, stencil: true }),
		"bc1-rgba-unorm" | "bc4-r-unorm" | "etc2-rgb8unorm" | "eac-r11unorm" => compressedFacts(8),
		"bc3-rgba-unorm" | "bc5-rg-unorm" | "bc7-rgba-unorm" | "etc2-rgba8unorm" | "eac-rg11unorm" |
			"astc-4x4-unorm" => compressedFacts(16),
	};
}

export function isDepthFormat(format: string): boolean {
	return format == "depth16unorm" || format == "depth32float" || format == "depth24plus-stencil8";
}

export function isStencilFormat(format: string): boolean {
	return format == "depth24plus-stencil8";
}

export function isIntegerFormat(format: string): boolean {
	return format == "r32uint" ||
		format == "rgba8uint" ||
		format == "rgba8sint" ||
		format == "rgba16uint" ||
		format == "rgba32uint";
}
