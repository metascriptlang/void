import {
	DEFAULT_COMPARE,
	DEFAULT_STENCIL_OPERATION,
	GPUAddressMode,
	GPUBlendFactor,
	GPUBlendOperation,
	GPUCompareFunction,
	GPUCullMode,
	GPUFrontFace,
	GPUPrimitiveTopology,
	GPUStencilFaceState,
	GPUStencilOperation,
	GPUTextureFormat,
	GPUVertexFormat,
	textureFormatFacts,
} from "../types.ms";
import { isIntegerFormat } from "../validate.ms";
import {
	GL_ALWAYS,
	GL_BACK,
	GL_BYTE,
	GL_CCW,
	GL_CLAMP_TO_EDGE,
	GL_COMPRESSED_R11_EAC,
	GL_COMPRESSED_RED_RGTC1,
	GL_COMPRESSED_RG11_EAC,
	GL_COMPRESSED_RGB8_ETC2,
	GL_COMPRESSED_RGBA8_ETC2_EAC,
	GL_COMPRESSED_RGBA_ASTC_4X4,
	GL_COMPRESSED_RGBA_BPTC_UNORM,
	GL_COMPRESSED_RGBA_S3TC_DXT1,
	GL_COMPRESSED_RGBA_S3TC_DXT5,
	GL_COMPRESSED_RG_RGTC2,
	GL_CONSTANT_COLOR,
	GL_CW,
	GL_DECR,
	GL_DECR_WRAP,
	GL_DEPTH32F_STENCIL8,
	GL_DEPTH_COMPONENT,
	GL_DEPTH_COMPONENT16,
	GL_DEPTH_COMPONENT32F,
	GL_DEPTH_STENCIL,
	GL_DST_ALPHA,
	GL_DST_COLOR,
	GL_EQUAL,
	GL_FLOAT,
	GL_FLOAT_32_UNSIGNED_INT_24_8_REV,
	GL_FRONT,
	GL_FUNC_ADD,
	GL_FUNC_REVERSE_SUBTRACT,
	GL_FUNC_SUBTRACT,
	GL_GEQUAL,
	GL_GREATER,
	GL_HALF_FLOAT,
	GL_INCR,
	GL_INCR_WRAP,
	GL_INT,
	GL_INVERT,
	GL_KEEP,
	GL_LEQUAL,
	GL_LESS,
	GL_LINES,
	GL_LINE_STRIP,
	GL_MAX,
	GL_MIN,
	GL_MIRRORED_REPEAT,
	GL_NEVER,
	GL_NOTEQUAL,
	GL_ONE,
	GL_ONE_MINUS_CONSTANT_COLOR,
	GL_ONE_MINUS_DST_ALPHA,
	GL_ONE_MINUS_DST_COLOR,
	GL_ONE_MINUS_SRC_ALPHA,
	GL_ONE_MINUS_SRC_COLOR,
	GL_POINTS,
	GL_R11F_G11F_B10F,
	GL_R16F,
	GL_R32F,
	GL_R32UI,
	GL_R8,
	GL_RED,
	GL_RED_INTEGER,
	GL_REPEAT,
	GL_REPLACE,
	GL_RG,
	GL_RG16F,
	GL_RG32F,
	GL_RG8,
	GL_RGB,
	GL_RGB10_A2,
	GL_RGBA,
	GL_RGBA16F,
	GL_RGBA16UI,
	GL_RGBA32F,
	GL_RGBA32UI,
	GL_RGBA8,
	GL_RGBA8I,
	GL_RGBA8UI,
	GL_RGBA_INTEGER,
	GL_SHORT,
	GL_SRC_ALPHA,
	GL_SRC_ALPHA_SATURATE,
	GL_SRC_COLOR,
	GL_SRGB8_ALPHA8,
	GL_TRIANGLES,
	GL_TRIANGLE_STRIP,
	GL_UNSIGNED_BYTE,
	GL_UNSIGNED_INT,
	GL_UNSIGNED_INT_10F_11F_11F_REV,
	GL_UNSIGNED_INT_2_10_10_10_REV,
	GL_UNSIGNED_SHORT,
	GL_ZERO,
} from "./constants";
import { stopOnMember } from "./stop";

export struct FormatInfo {
	internalFormat: int32;
	pixelFormat: int32;
	pixelType: int32;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
	integer: boolean;
	// The bits of a float channel, 0 for others: GLES draws into those formats with an extension.
	floatBits: int32;
}

struct GlFormat {
	internalFormat: int32;
	pixelFormat: int32;
	pixelType: int32;
	floatBits: int32;
}

function glFormat(internalFormat: int32, pixelFormat: int32, pixelType: int32): GlFormat {
	return {
		internalFormat: internalFormat,
		pixelFormat: pixelFormat,
		pixelType: pixelType,
		floatBits: 0,
	};
}

function floatFormat(
	internalFormat: int32, pixelFormat: int32, pixelType: int32, floatBits: int32,
): GlFormat {
	return { ...glFormat(internalFormat, pixelFormat, pixelType), floatBits: floatBits };
}

function compressedFormat(internalFormat: int32): GlFormat {
	return glFormat(internalFormat, 0, 0);
}

const NO_GL_FORMAT: GlFormat = glFormat(0, 0, 0);

function nativeFormat(format: GPUTextureFormat): GlFormat {
	return match (format) {
		"r8unorm" => glFormat(GL_R8, GL_RED, GL_UNSIGNED_BYTE),
		"rg8unorm" => glFormat(GL_RG8, GL_RG, GL_UNSIGNED_BYTE),
		"rgba8unorm" => glFormat(GL_RGBA8, GL_RGBA, GL_UNSIGNED_BYTE),
		"rgba8unorm-srgb" => glFormat(GL_SRGB8_ALPHA8, GL_RGBA, GL_UNSIGNED_BYTE),
		"bgra8unorm" | "bgra8unorm-srgb" => NO_GL_FORMAT,
		"rgba8uint" => glFormat(GL_RGBA8UI, GL_RGBA_INTEGER, GL_UNSIGNED_BYTE),
		"rgba8sint" => glFormat(GL_RGBA8I, GL_RGBA_INTEGER, GL_BYTE),
		"r16float" => floatFormat(GL_R16F, GL_RED, GL_HALF_FLOAT, 16),
		"rg16float" => floatFormat(GL_RG16F, GL_RG, GL_HALF_FLOAT, 16),
		"rgba16float" => floatFormat(GL_RGBA16F, GL_RGBA, GL_HALF_FLOAT, 16),
		"rgba16uint" => glFormat(GL_RGBA16UI, GL_RGBA_INTEGER, GL_UNSIGNED_SHORT),
		"r32float" => floatFormat(GL_R32F, GL_RED, GL_FLOAT, 32),
		"rg32float" => floatFormat(GL_RG32F, GL_RG, GL_FLOAT, 32),
		"rgba32float" => floatFormat(GL_RGBA32F, GL_RGBA, GL_FLOAT, 32),
		"rgba32uint" => glFormat(GL_RGBA32UI, GL_RGBA_INTEGER, GL_UNSIGNED_INT),
		"r32uint" => glFormat(GL_R32UI, GL_RED_INTEGER, GL_UNSIGNED_INT),
		"rgb10a2unorm" => glFormat(GL_RGB10_A2, GL_RGBA, GL_UNSIGNED_INT_2_10_10_10_REV),
		"rg11b10ufloat" =>
			floatFormat(GL_R11F_G11F_B10F, GL_RGB, GL_UNSIGNED_INT_10F_11F_11F_REV, 32),
		"depth16unorm" => glFormat(GL_DEPTH_COMPONENT16, GL_DEPTH_COMPONENT, GL_UNSIGNED_SHORT),
		"depth32float" => glFormat(GL_DEPTH_COMPONENT32F, GL_DEPTH_COMPONENT, GL_FLOAT),
		"depth24plus-stencil8" =>
			glFormat(GL_DEPTH32F_STENCIL8, GL_DEPTH_STENCIL, GL_FLOAT_32_UNSIGNED_INT_24_8_REV),
		"bc1-rgba-unorm" => compressedFormat(GL_COMPRESSED_RGBA_S3TC_DXT1),
		"bc3-rgba-unorm" => compressedFormat(GL_COMPRESSED_RGBA_S3TC_DXT5),
		"bc4-r-unorm" => compressedFormat(GL_COMPRESSED_RED_RGTC1),
		"bc5-rg-unorm" => compressedFormat(GL_COMPRESSED_RG_RGTC2),
		"bc7-rgba-unorm" => compressedFormat(GL_COMPRESSED_RGBA_BPTC_UNORM),
		"etc2-rgb8unorm" => compressedFormat(GL_COMPRESSED_RGB8_ETC2),
		"etc2-rgba8unorm" => compressedFormat(GL_COMPRESSED_RGBA8_ETC2_EAC),
		"eac-r11unorm" => compressedFormat(GL_COMPRESSED_R11_EAC),
		"eac-rg11unorm" => compressedFormat(GL_COMPRESSED_RG11_EAC),
		"astc-4x4-unorm" => compressedFormat(GL_COMPRESSED_RGBA_ASTC_4X4),
	};
}

export function formatInfo(format: GPUTextureFormat, member: string): FormatInfo {
	const facts = textureFormatFacts(format);
	const native = nativeFormat(format);
	if (native.internalFormat == 0) { stopOnMember(member, format); }
	return {
		internalFormat: native.internalFormat,
		pixelFormat: native.pixelFormat,
		pixelType: native.pixelType,
		blockBytes: facts.blockBytes,
		blockSide: facts.blockSide,
		depth: facts.depth,
		stencil: facts.stencil,
		integer: isIntegerFormat(format),
		floatBits: native.floatBits,
	};
}

export function compareFunction(compare: GPUCompareFunction): int32 {
	return match (compare) {
		"never" => GL_NEVER,
		"less" => GL_LESS,
		"equal" => GL_EQUAL,
		"less-equal" => GL_LEQUAL,
		"greater" => GL_GREATER,
		"not-equal" => GL_NOTEQUAL,
		"greater-equal" => GL_GEQUAL,
		"always" => GL_ALWAYS,
	};
}

export function cullFace(cull: GPUCullMode): int32 {
	return match (cull) {
		"none" => 0,
		"front" => GL_FRONT,
		"back" => GL_BACK,
	};
}

export function frontFace(face: GPUFrontFace): int32 {
	return match (face) {
		"ccw" => GL_CCW,
		"cw" => GL_CW,
	};
}

export function blendFactor(factor: GPUBlendFactor): int32 {
	return match (factor) {
		"zero" => GL_ZERO,
		"one" => GL_ONE,
		"src" => GL_SRC_COLOR,
		"one-minus-src" => GL_ONE_MINUS_SRC_COLOR,
		"src-alpha" => GL_SRC_ALPHA,
		"one-minus-src-alpha" => GL_ONE_MINUS_SRC_ALPHA,
		"dst" => GL_DST_COLOR,
		"one-minus-dst" => GL_ONE_MINUS_DST_COLOR,
		"dst-alpha" => GL_DST_ALPHA,
		"one-minus-dst-alpha" => GL_ONE_MINUS_DST_ALPHA,
		"src-alpha-saturated" => GL_SRC_ALPHA_SATURATE,
		"constant" => GL_CONSTANT_COLOR,
		"one-minus-constant" => GL_ONE_MINUS_CONSTANT_COLOR,
	};
}

export function blendOperation(operation: GPUBlendOperation): int32 {
	return match (operation) {
		"add" => GL_FUNC_ADD,
		"subtract" => GL_FUNC_SUBTRACT,
		"reverse-subtract" => GL_FUNC_REVERSE_SUBTRACT,
		"min" => GL_MIN,
		"max" => GL_MAX,
	};
}

struct VertexFormatInfo {
	components: int32;
	componentType: int32;
	normalized: int32;
	integer: boolean;
}

function vertexFormat(
	components: int32,
	componentType: int32,
	normalized: int32,
	integer: boolean,
): VertexFormatInfo {
	return {
		components: components,
		componentType: componentType,
		normalized: normalized,
		integer: integer,
	};
}

export function vertexFormatInfo(format: GPUVertexFormat): VertexFormatInfo {
	return match (format) {
		"uint8x2" => vertexFormat(2, GL_UNSIGNED_BYTE, 0, true),
		"uint8x4" => vertexFormat(4, GL_UNSIGNED_BYTE, 0, true),
		"sint8x2" => vertexFormat(2, GL_BYTE, 0, true),
		"sint8x4" => vertexFormat(4, GL_BYTE, 0, true),
		"unorm8x2" => vertexFormat(2, GL_UNSIGNED_BYTE, 1, false),
		"unorm8x4" => vertexFormat(4, GL_UNSIGNED_BYTE, 1, false),
		"snorm8x2" => vertexFormat(2, GL_BYTE, 1, false),
		"snorm8x4" => vertexFormat(4, GL_BYTE, 1, false),
		"uint16x2" => vertexFormat(2, GL_UNSIGNED_SHORT, 0, true),
		"uint16x4" => vertexFormat(4, GL_UNSIGNED_SHORT, 0, true),
		"sint16x2" => vertexFormat(2, GL_SHORT, 0, true),
		"sint16x4" => vertexFormat(4, GL_SHORT, 0, true),
		"unorm16x2" => vertexFormat(2, GL_UNSIGNED_SHORT, 1, false),
		"unorm16x4" => vertexFormat(4, GL_UNSIGNED_SHORT, 1, false),
		"snorm16x2" => vertexFormat(2, GL_SHORT, 1, false),
		"snorm16x4" => vertexFormat(4, GL_SHORT, 1, false),
		"float16x2" => vertexFormat(2, GL_HALF_FLOAT, 0, false),
		"float16x4" => vertexFormat(4, GL_HALF_FLOAT, 0, false),
		"float32" => vertexFormat(1, GL_FLOAT, 0, false),
		"float32x2" => vertexFormat(2, GL_FLOAT, 0, false),
		"float32x3" => vertexFormat(3, GL_FLOAT, 0, false),
		"float32x4" => vertexFormat(4, GL_FLOAT, 0, false),
		"uint32" => vertexFormat(1, GL_UNSIGNED_INT, 0, true),
		"uint32x2" => vertexFormat(2, GL_UNSIGNED_INT, 0, true),
		"uint32x3" => vertexFormat(3, GL_UNSIGNED_INT, 0, true),
		"uint32x4" => vertexFormat(4, GL_UNSIGNED_INT, 0, true),
		"sint32" => vertexFormat(1, GL_INT, 0, true),
		"sint32x2" => vertexFormat(2, GL_INT, 0, true),
		"sint32x3" => vertexFormat(3, GL_INT, 0, true),
		"sint32x4" => vertexFormat(4, GL_INT, 0, true),
	};
}

export function primitiveMode(topology: GPUPrimitiveTopology): int32 {
	return match (topology) {
		"point-list" => GL_POINTS,
		"line-list" => GL_LINES,
		"line-strip" => GL_LINE_STRIP,
		"triangle-list" => GL_TRIANGLES,
		"triangle-strip" => GL_TRIANGLE_STRIP,
	};
}

function stencilOperation(operation: GPUStencilOperation): int32 {
	return match (operation) {
		"keep" => GL_KEEP,
		"zero" => GL_ZERO,
		"replace" => GL_REPLACE,
		"invert" => GL_INVERT,
		"increment-clamp" => GL_INCR,
		"decrement-clamp" => GL_DECR,
		"increment-wrap" => GL_INCR_WRAP,
		"decrement-wrap" => GL_DECR_WRAP,
	};
}

export struct StencilFace {
	compare: int32;
	failOp: int32;
	depthFailOp: int32;
	passOp: int32;
}

export function stencilFace(face: GPUStencilFaceState): StencilFace {
	return {
		compare: compareFunction(face.compare ?? DEFAULT_COMPARE),
		failOp: stencilOperation(face.failOp ?? DEFAULT_STENCIL_OPERATION),
		depthFailOp: stencilOperation(face.depthFailOp ?? DEFAULT_STENCIL_OPERATION),
		passOp: stencilOperation(face.passOp ?? DEFAULT_STENCIL_OPERATION),
	};
}

export function addressMode(mode: GPUAddressMode): int32 {
	return match (mode) {
		"clamp-to-edge" => GL_CLAMP_TO_EDGE,
		"repeat" => GL_REPEAT,
		"mirror-repeat" => GL_MIRRORED_REPEAT,
	};
}
