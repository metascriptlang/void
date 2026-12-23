import { GPUFeatureName, GPUVertexBaseType, GPUVertexFormat } from "./names.ms";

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
	index: int32;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

export const FORMAT_COUNT = 32;

function colorFacts(index: int32, blockBytes: int32): TextureFormatFacts {
	return { index: index, blockBytes: blockBytes, blockSide: 1, depth: false, stencil: false };
}

function compressedFacts(index: int32, blockBytes: int32): TextureFormatFacts {
	return { index: index, blockBytes: blockBytes, blockSide: 4, depth: false, stencil: false };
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

@noinline export function stopOnFormat(
	backend: string,
	member: string,
	value: string,
): TextureFormatFacts {
	console.log(`webgpu ${backend}: ${member} '${value}' is not supported`);
	unreachable;
}

export function textureFormatFacts(
	format: string,
	member: string,
	backend: string,
): TextureFormatFacts {
	return match (format) {
		"r8unorm" => colorFacts(0, 1),
		"rg8unorm" => colorFacts(1, 2),
		"rgba8unorm" => colorFacts(2, 4),
		"rgba8unorm-srgb" => colorFacts(3, 4),
		"bgra8unorm" => colorFacts(4, 4),
		"bgra8unorm-srgb" => colorFacts(5, 4),
		"rgba8uint" => colorFacts(6, 4),
		"rgba8sint" => colorFacts(7, 4),
		"r16float" => colorFacts(8, 2),
		"rg16float" => colorFacts(9, 4),
		"rgba16float" => colorFacts(10, 8),
		"rgba16uint" => colorFacts(11, 8),
		"r32float" => colorFacts(12, 4),
		"rg32float" => colorFacts(13, 8),
		"rgba32float" => colorFacts(14, 16),
		"rgba32uint" => colorFacts(15, 16),
		"r32uint" => colorFacts(16, 4),
		"rgb10a2unorm" => colorFacts(17, 4),
		"rg11b10ufloat" => colorFacts(18, 4),
		"depth16unorm" => ({ index: 19, blockBytes: 2, blockSide: 1, depth: true, stencil: false }),
		"depth32float" => ({ index: 20, blockBytes: 4, blockSide: 1, depth: true, stencil: false }),
		"depth24plus-stencil8" => ({
			index: 21,
			blockBytes: 8,
			blockSide: 1,
			depth: true,
			stencil: true,
		}),
		"bc1-rgba-unorm" => compressedFacts(22, 8),
		"bc3-rgba-unorm" => compressedFacts(23, 16),
		"bc4-r-unorm" => compressedFacts(24, 8),
		"bc5-rg-unorm" => compressedFacts(25, 16),
		"bc7-rgba-unorm" => compressedFacts(26, 16),
		"etc2-rgb8unorm" => compressedFacts(27, 8),
		"etc2-rgba8unorm" => compressedFacts(28, 16),
		"eac-r11unorm" => compressedFacts(29, 8),
		"eac-rg11unorm" => compressedFacts(30, 16),
		"astc-4x4-unorm" => compressedFacts(31, 16),
		_ => stopOnFormat(backend, member, format),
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
