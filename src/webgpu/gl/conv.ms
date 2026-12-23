import {
	FORMAT_COUNT,
	GPUStencilFaceState,
	GPUTextureFormat,
	addressModeNative,
	blendFactorNative,
	blendOperationNative,
	compareNative,
	nativeAt,
	stencilOperationNative,
	stopOnFormat,
	textureFormatFacts,
	topologyNative,
	vertexFormatNative,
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
	needsColorBufferFloat: boolean;
}

struct GlFormat {
	internalFormat: int32;
	pixelFormat: int32;
	pixelType: int32;
	needsColorBufferFloat: boolean;
}

const NO_GL_FORMAT: GlFormat = { internalFormat: 0, pixelFormat: 0, pixelType: 0, needsColorBufferFloat: false };

function compressedFormat(internalFormat: int32): GlFormat {
	return { internalFormat: internalFormat, pixelFormat: 0, pixelType: 0, needsColorBufferFloat: false };
}

const GL_FORMATS: GlFormat[] = [
	{ internalFormat: GL_R8, pixelFormat: GL_RED, pixelType: GL_UNSIGNED_BYTE, needsColorBufferFloat: false },
	{ internalFormat: GL_RG8, pixelFormat: GL_RG, pixelType: GL_UNSIGNED_BYTE, needsColorBufferFloat: false },
	{ internalFormat: GL_RGBA8, pixelFormat: GL_RGBA, pixelType: GL_UNSIGNED_BYTE, needsColorBufferFloat: false },
	{ internalFormat: GL_SRGB8_ALPHA8, pixelFormat: GL_RGBA, pixelType: GL_UNSIGNED_BYTE, needsColorBufferFloat: false },
	NO_GL_FORMAT,
	NO_GL_FORMAT,
	{ internalFormat: GL_RGBA8UI, pixelFormat: GL_RGBA_INTEGER, pixelType: GL_UNSIGNED_BYTE, needsColorBufferFloat: false },
	{ internalFormat: GL_RGBA8I, pixelFormat: GL_RGBA_INTEGER, pixelType: GL_BYTE, needsColorBufferFloat: false },
	{ internalFormat: GL_R16F, pixelFormat: GL_RED, pixelType: GL_HALF_FLOAT, needsColorBufferFloat: false },
	{ internalFormat: GL_RG16F, pixelFormat: GL_RG, pixelType: GL_HALF_FLOAT, needsColorBufferFloat: false },
	{ internalFormat: GL_RGBA16F, pixelFormat: GL_RGBA, pixelType: GL_HALF_FLOAT, needsColorBufferFloat: false },
	{ internalFormat: GL_RGBA16UI, pixelFormat: GL_RGBA_INTEGER, pixelType: GL_UNSIGNED_SHORT, needsColorBufferFloat: false },
	{ internalFormat: GL_R32F, pixelFormat: GL_RED, pixelType: GL_FLOAT, needsColorBufferFloat: true },
	{ internalFormat: GL_RG32F, pixelFormat: GL_RG, pixelType: GL_FLOAT, needsColorBufferFloat: true },
	{ internalFormat: GL_RGBA32F, pixelFormat: GL_RGBA, pixelType: GL_FLOAT, needsColorBufferFloat: true },
	{ internalFormat: GL_RGBA32UI, pixelFormat: GL_RGBA_INTEGER, pixelType: GL_UNSIGNED_INT, needsColorBufferFloat: false },
	{ internalFormat: GL_R32UI, pixelFormat: GL_RED_INTEGER, pixelType: GL_UNSIGNED_INT, needsColorBufferFloat: false },
	{ internalFormat: GL_RGB10_A2, pixelFormat: GL_RGBA, pixelType: GL_UNSIGNED_INT_2_10_10_10_REV, needsColorBufferFloat: false },
	{ internalFormat: GL_R11F_G11F_B10F, pixelFormat: GL_RGB, pixelType: GL_UNSIGNED_INT_10F_11F_11F_REV, needsColorBufferFloat: true },
	{ internalFormat: GL_DEPTH_COMPONENT16, pixelFormat: GL_DEPTH_COMPONENT, pixelType: GL_UNSIGNED_SHORT, needsColorBufferFloat: false },
	{ internalFormat: GL_DEPTH_COMPONENT32F, pixelFormat: GL_DEPTH_COMPONENT, pixelType: GL_FLOAT, needsColorBufferFloat: false },
	{ internalFormat: GL_DEPTH32F_STENCIL8, pixelFormat: GL_DEPTH_STENCIL, pixelType: GL_FLOAT_32_UNSIGNED_INT_24_8_REV, needsColorBufferFloat: false },
	compressedFormat(GL_COMPRESSED_RGBA_S3TC_DXT1),
	compressedFormat(GL_COMPRESSED_RGBA_S3TC_DXT5),
	compressedFormat(GL_COMPRESSED_RED_RGTC1),
	compressedFormat(GL_COMPRESSED_RG_RGTC2),
	compressedFormat(GL_COMPRESSED_RGBA_BPTC_UNORM),
	compressedFormat(GL_COMPRESSED_RGB8_ETC2),
	compressedFormat(GL_COMPRESSED_RGBA8_ETC2_EAC),
	compressedFormat(GL_COMPRESSED_R11_EAC),
	compressedFormat(GL_COMPRESSED_RG11_EAC),
	compressedFormat(GL_COMPRESSED_RGBA_ASTC_4X4),
];

export function formatInfo(format: GPUTextureFormat, member: string): FormatInfo {
	const value: string = format;
	const facts = textureFormatFacts(value, member, "gl");
	const native = nativeAt(GL_FORMATS, FORMAT_COUNT, facts.index, "gl", "GL format");
	if (native.internalFormat == 0) { stopOnFormat("gl", member, value); }
	return {
		internalFormat: native.internalFormat,
		pixelFormat: native.pixelFormat,
		pixelType: native.pixelType,
		blockBytes: facts.blockBytes,
		blockSide: facts.blockSide,
		depth: facts.depth,
		stencil: facts.stencil,
		integer: isIntegerFormat(value),
		needsColorBufferFloat: native.needsColorBufferFloat,
	};
}

const COMPARE_FUNCTIONS: int32[] = [GL_NEVER, GL_LESS, GL_EQUAL, GL_LEQUAL, GL_GREATER, GL_NOTEQUAL, GL_GEQUAL, GL_ALWAYS];

export function compareFunction(compare: string | null, member: string): int32 { return compareNative(COMPARE_FUNCTIONS, compare, member, "gl"); }

export function cullFace(cull: string): int32 {
	return match (cull) {
		"none" => 0,
		"front" => GL_FRONT,
		"back" => GL_BACK,
		_ => stopOnMember("primitive.cullMode", cull),
	};
}

export function frontFace(face: string): int32 {
	return match (face) {
		"ccw" => GL_CCW,
		"cw" => GL_CW,
		_ => stopOnMember("primitive.frontFace", face),
	};
}

const BLEND_FACTORS: int32[] = [
	GL_ZERO, GL_ONE, GL_SRC_COLOR, GL_ONE_MINUS_SRC_COLOR, GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_DST_COLOR, GL_ONE_MINUS_DST_COLOR,
	GL_DST_ALPHA, GL_ONE_MINUS_DST_ALPHA, GL_SRC_ALPHA_SATURATE, GL_CONSTANT_COLOR, GL_ONE_MINUS_CONSTANT_COLOR,
];

export function blendFactor(factor: string | null, member: string): int32 { return blendFactorNative(BLEND_FACTORS, factor, member, "gl"); }

export function destinationFactor(factor: string | null, member: string): int32 {
	if (factor == null) { return GL_ZERO; }
	return blendFactor(factor, member);
}

const BLEND_OPERATIONS: int32[] = [GL_FUNC_ADD, GL_FUNC_SUBTRACT, GL_FUNC_REVERSE_SUBTRACT, GL_MIN, GL_MAX];

export function blendOperation(operation: string, member: string): int32 { return blendOperationNative(BLEND_OPERATIONS, operation, member, "gl"); }

struct VertexFormatInfo {
	components: int32;
	componentType: int32;
	normalized: int32;
	integer: boolean;
}

function vertexFormat(components: int32, componentType: int32, normalized: int32, integer: boolean): VertexFormatInfo {
	return { components: components, componentType: componentType, normalized: normalized, integer: integer };
}

const VERTEX_FORMATS: VertexFormatInfo[] = [
	vertexFormat(2, GL_UNSIGNED_BYTE, 0, true),
	vertexFormat(4, GL_UNSIGNED_BYTE, 0, true),
	vertexFormat(2, GL_BYTE, 0, true),
	vertexFormat(4, GL_BYTE, 0, true),
	vertexFormat(2, GL_UNSIGNED_BYTE, 1, false),
	vertexFormat(4, GL_UNSIGNED_BYTE, 1, false),
	vertexFormat(2, GL_BYTE, 1, false),
	vertexFormat(4, GL_BYTE, 1, false),
	vertexFormat(2, GL_UNSIGNED_SHORT, 0, true),
	vertexFormat(4, GL_UNSIGNED_SHORT, 0, true),
	vertexFormat(2, GL_SHORT, 0, true),
	vertexFormat(4, GL_SHORT, 0, true),
	vertexFormat(2, GL_UNSIGNED_SHORT, 1, false),
	vertexFormat(4, GL_UNSIGNED_SHORT, 1, false),
	vertexFormat(2, GL_SHORT, 1, false),
	vertexFormat(4, GL_SHORT, 1, false),
	vertexFormat(2, GL_HALF_FLOAT, 0, false),
	vertexFormat(4, GL_HALF_FLOAT, 0, false),
	vertexFormat(1, GL_FLOAT, 0, false),
	vertexFormat(2, GL_FLOAT, 0, false),
	vertexFormat(3, GL_FLOAT, 0, false),
	vertexFormat(4, GL_FLOAT, 0, false),
	vertexFormat(1, GL_UNSIGNED_INT, 0, true),
	vertexFormat(2, GL_UNSIGNED_INT, 0, true),
	vertexFormat(3, GL_UNSIGNED_INT, 0, true),
	vertexFormat(4, GL_UNSIGNED_INT, 0, true),
	vertexFormat(1, GL_INT, 0, true),
	vertexFormat(2, GL_INT, 0, true),
	vertexFormat(3, GL_INT, 0, true),
	vertexFormat(4, GL_INT, 0, true),
];

export function vertexFormatInfo(format: string): VertexFormatInfo { return vertexFormatNative(VERTEX_FORMATS, format, "vertex attribute format", "gl"); }

const PRIMITIVE_MODES: int32[] = [GL_POINTS, GL_LINES, GL_LINE_STRIP, GL_TRIANGLES, GL_TRIANGLE_STRIP];

export function primitiveMode(topology: string | null): int32 { return topologyNative(PRIMITIVE_MODES, topology, "primitive.topology", "gl"); }

const STENCIL_OPERATIONS: int32[] = [GL_KEEP, GL_ZERO, GL_REPLACE, GL_INVERT, GL_INCR, GL_DECR, GL_INCR_WRAP, GL_DECR_WRAP];

function stencilOperation(operation: string, member: string): int32 { return stencilOperationNative(STENCIL_OPERATIONS, operation, member, "gl"); }

export struct StencilFace {
	compare: int32;
	failOp: int32;
	depthFailOp: int32;
	passOp: int32;
}

export function stencilFace(face: GPUStencilFaceState, member: string): StencilFace {
	return {
		compare: compareFunction(face.compare, `${member}.compare`),
		failOp: stencilOperation(face.failOp ?? "", `${member}.failOp`),
		depthFailOp: stencilOperation(face.depthFailOp ?? "", `${member}.depthFailOp`),
		passOp: stencilOperation(face.passOp ?? "", `${member}.passOp`),
	};
}

const ADDRESS_MODES: int32[] = [GL_CLAMP_TO_EDGE, GL_REPEAT, GL_MIRRORED_REPEAT];

export function addressMode(mode: string, member: string): int32 { return addressModeNative(ADDRESS_MODES, mode, member, "gl"); }
