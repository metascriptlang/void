import {
	LOAD_OP_CLEAR,
	LOAD_OP_LOAD,
	SHADER_STAGE_COMPUTE,
	SHADER_STAGE_FRAGMENT,
	SHADER_STAGE_VERTEX,
	STAGE_COMPUTE_SHADER,
	STAGE_FRAGMENT_SHADER,
	STAGE_VERTEX_SHADER,
	STORE_OP_DONT_CARE,
	STORE_OP_STORE,
} from "../constants";
import {
	GPUBlendFactor,
	GPUBlendOperation,
	GPUCullMode,
	GPUFrontFace,
	GPUIndexFormat,
	GPULoadOp,
	GPUPrimitiveTopology,
	GPUShaderStage,
	GPUStencilOperation,
	GPUStoreOp,
	GPUVertexFormat,
	GPUVertexStepMode,
} from "../../types.ms";
import { hasFlag } from "../../types/flags.ms";
import { stopOnMember } from "../../types/stop.ms";

@include("vulkan/vulkan_core.h");
extern const VK_PRIMITIVE_TOPOLOGY_POINT_LIST: uint32;
extern const VK_PRIMITIVE_TOPOLOGY_LINE_LIST: uint32;
extern const VK_PRIMITIVE_TOPOLOGY_LINE_STRIP: uint32;
extern const VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST: uint32;
extern const VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP: uint32;
extern const VK_CULL_MODE_NONE: uint32;
extern const VK_CULL_MODE_FRONT_BIT: uint32;
extern const VK_CULL_MODE_BACK_BIT: uint32;
extern const VK_FRONT_FACE_COUNTER_CLOCKWISE: uint32;
extern const VK_FRONT_FACE_CLOCKWISE: uint32;
extern const VK_STENCIL_OP_KEEP: uint32;
extern const VK_STENCIL_OP_ZERO: uint32;
extern const VK_STENCIL_OP_REPLACE: uint32;
extern const VK_STENCIL_OP_INVERT: uint32;
extern const VK_STENCIL_OP_INCREMENT_AND_CLAMP: uint32;
extern const VK_STENCIL_OP_DECREMENT_AND_CLAMP: uint32;
extern const VK_STENCIL_OP_INCREMENT_AND_WRAP: uint32;
extern const VK_STENCIL_OP_DECREMENT_AND_WRAP: uint32;
extern const VK_BLEND_FACTOR_ZERO: uint32;
extern const VK_BLEND_FACTOR_ONE: uint32;
extern const VK_BLEND_FACTOR_SRC_COLOR: uint32;
extern const VK_BLEND_FACTOR_ONE_MINUS_SRC_COLOR: uint32;
extern const VK_BLEND_FACTOR_SRC_ALPHA: uint32;
extern const VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA: uint32;
extern const VK_BLEND_FACTOR_DST_COLOR: uint32;
extern const VK_BLEND_FACTOR_ONE_MINUS_DST_COLOR: uint32;
extern const VK_BLEND_FACTOR_DST_ALPHA: uint32;
extern const VK_BLEND_FACTOR_ONE_MINUS_DST_ALPHA: uint32;
extern const VK_BLEND_FACTOR_SRC_ALPHA_SATURATE: uint32;
extern const VK_BLEND_FACTOR_CONSTANT_COLOR: uint32;
extern const VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_COLOR: uint32;
extern const VK_BLEND_OP_ADD: uint32;
extern const VK_BLEND_OP_SUBTRACT: uint32;
extern const VK_BLEND_OP_REVERSE_SUBTRACT: uint32;
extern const VK_BLEND_OP_MIN: uint32;
extern const VK_BLEND_OP_MAX: uint32;
extern const VK_FORMAT_R8G8_UINT: uint32;
extern const VK_FORMAT_R8G8B8A8_UINT: uint32;
extern const VK_FORMAT_R8G8_SINT: uint32;
extern const VK_FORMAT_R8G8B8A8_SINT: uint32;
extern const VK_FORMAT_R8G8_UNORM: uint32;
extern const VK_FORMAT_R8G8B8A8_UNORM: uint32;
extern const VK_FORMAT_R8G8_SNORM: uint32;
extern const VK_FORMAT_R8G8B8A8_SNORM: uint32;
extern const VK_FORMAT_R16G16_UINT: uint32;
extern const VK_FORMAT_R16G16B16A16_UINT: uint32;
extern const VK_FORMAT_R16G16_SINT: uint32;
extern const VK_FORMAT_R16G16B16A16_SINT: uint32;
extern const VK_FORMAT_R16G16_UNORM: uint32;
extern const VK_FORMAT_R16G16B16A16_UNORM: uint32;
extern const VK_FORMAT_R16G16_SNORM: uint32;
extern const VK_FORMAT_R16G16B16A16_SNORM: uint32;
extern const VK_FORMAT_R16G16_SFLOAT: uint32;
extern const VK_FORMAT_R16G16B16A16_SFLOAT: uint32;
extern const VK_FORMAT_R32_SFLOAT: uint32;
extern const VK_FORMAT_R32G32_SFLOAT: uint32;
extern const VK_FORMAT_R32G32B32_SFLOAT: uint32;
extern const VK_FORMAT_R32G32B32A32_SFLOAT: uint32;
extern const VK_FORMAT_R32_UINT: uint32;
extern const VK_FORMAT_R32G32_UINT: uint32;
extern const VK_FORMAT_R32G32B32_UINT: uint32;
extern const VK_FORMAT_R32G32B32A32_UINT: uint32;
extern const VK_FORMAT_R32_SINT: uint32;
extern const VK_FORMAT_R32G32_SINT: uint32;
extern const VK_FORMAT_R32G32B32_SINT: uint32;
extern const VK_FORMAT_R32G32B32A32_SINT: uint32;
extern const VK_VERTEX_INPUT_RATE_VERTEX: uint32;
extern const VK_VERTEX_INPUT_RATE_INSTANCE: uint32;
extern const VK_INDEX_TYPE_UINT16: int32;
extern const VK_INDEX_TYPE_UINT32: int32;

export function loadOp(op: GPULoadOp | null, member: string): uint32 {
	const value: string = op ?? "";
	return match (value) {
		"load" => LOAD_OP_LOAD,
		"clear" => LOAD_OP_CLEAR,
		_ => stopOnMember("vulkan", member, value),
	};
}

export function storeOp(op: GPUStoreOp | null, member: string): uint32 {
	const value: string = op ?? "";
	return match (value) {
		"store" => STORE_OP_STORE,
		"discard" => STORE_OP_DONT_CARE,
		_ => stopOnMember("vulkan", member, value),
	};
}

export function shaderStages(visibility: int32): uint32 {
	let stages: uint32 = 0;
	if (hasFlag(visibility, GPUShaderStage.VERTEX as int32)) { stages |= SHADER_STAGE_VERTEX; }
	if (hasFlag(visibility, GPUShaderStage.FRAGMENT as int32)) { stages |= SHADER_STAGE_FRAGMENT; }
	if (hasFlag(visibility, GPUShaderStage.COMPUTE as int32)) { stages |= SHADER_STAGE_COMPUTE; }
	return stages;
}

export function samplingStages(shaderStage: uint32): uint32 {
	let stages: uint32 = 0;
	if ((shaderStage & SHADER_STAGE_VERTEX) != 0) { stages |= STAGE_VERTEX_SHADER; }
	if ((shaderStage & SHADER_STAGE_FRAGMENT) != 0) { stages |= STAGE_FRAGMENT_SHADER; }
	if ((shaderStage & SHADER_STAGE_COMPUTE) != 0) { stages |= STAGE_COMPUTE_SHADER; }
	return stages;
}

export function topology(value: GPUPrimitiveTopology): uint32 {
	return match (value) {
		"point-list" => VK_PRIMITIVE_TOPOLOGY_POINT_LIST,
		"line-list" => VK_PRIMITIVE_TOPOLOGY_LINE_LIST,
		"line-strip" => VK_PRIMITIVE_TOPOLOGY_LINE_STRIP,
		"triangle-list" => VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,
		"triangle-strip" => VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP,
	};
}

export function indexType(format: GPUIndexFormat): int32 {
	return match (format) {
		"uint16" => VK_INDEX_TYPE_UINT16,
		"uint32" => VK_INDEX_TYPE_UINT32,
	};
}

export function cullMode(cull: GPUCullMode): uint32 {
	return match (cull) {
		"none" => VK_CULL_MODE_NONE,
		"front" => VK_CULL_MODE_FRONT_BIT,
		"back" => VK_CULL_MODE_BACK_BIT,
	};
}

export function frontFace(face: GPUFrontFace): uint32 {
	return match (face) {
		"ccw" => VK_FRONT_FACE_COUNTER_CLOCKWISE,
		"cw" => VK_FRONT_FACE_CLOCKWISE,
	};
}

export function stencilOp(op: GPUStencilOperation): uint32 {
	return match (op) {
		"keep" => VK_STENCIL_OP_KEEP,
		"zero" => VK_STENCIL_OP_ZERO,
		"replace" => VK_STENCIL_OP_REPLACE,
		"invert" => VK_STENCIL_OP_INVERT,
		"increment-clamp" => VK_STENCIL_OP_INCREMENT_AND_CLAMP,
		"decrement-clamp" => VK_STENCIL_OP_DECREMENT_AND_CLAMP,
		"increment-wrap" => VK_STENCIL_OP_INCREMENT_AND_WRAP,
		"decrement-wrap" => VK_STENCIL_OP_DECREMENT_AND_WRAP,
	};
}

export function blendFactor(factor: GPUBlendFactor): uint32 {
	return match (factor) {
		"zero" => VK_BLEND_FACTOR_ZERO,
		"one" => VK_BLEND_FACTOR_ONE,
		"src" => VK_BLEND_FACTOR_SRC_COLOR,
		"one-minus-src" => VK_BLEND_FACTOR_ONE_MINUS_SRC_COLOR,
		"src-alpha" => VK_BLEND_FACTOR_SRC_ALPHA,
		"one-minus-src-alpha" => VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
		"dst" => VK_BLEND_FACTOR_DST_COLOR,
		"one-minus-dst" => VK_BLEND_FACTOR_ONE_MINUS_DST_COLOR,
		"dst-alpha" => VK_BLEND_FACTOR_DST_ALPHA,
		"one-minus-dst-alpha" => VK_BLEND_FACTOR_ONE_MINUS_DST_ALPHA,
		"src-alpha-saturated" => VK_BLEND_FACTOR_SRC_ALPHA_SATURATE,
		"constant" => VK_BLEND_FACTOR_CONSTANT_COLOR,
		"one-minus-constant" => VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_COLOR,
	};
}

export function blendOp(operation: GPUBlendOperation): uint32 {
	return match (operation) {
		"add" => VK_BLEND_OP_ADD,
		"subtract" => VK_BLEND_OP_SUBTRACT,
		"reverse-subtract" => VK_BLEND_OP_REVERSE_SUBTRACT,
		"min" => VK_BLEND_OP_MIN,
		"max" => VK_BLEND_OP_MAX,
	};
}

export function vertexFormat(format: GPUVertexFormat): uint32 {
	return match (format) {
		"uint8x2" => VK_FORMAT_R8G8_UINT,
		"uint8x4" => VK_FORMAT_R8G8B8A8_UINT,
		"sint8x2" => VK_FORMAT_R8G8_SINT,
		"sint8x4" => VK_FORMAT_R8G8B8A8_SINT,
		"unorm8x2" => VK_FORMAT_R8G8_UNORM,
		"unorm8x4" => VK_FORMAT_R8G8B8A8_UNORM,
		"snorm8x2" => VK_FORMAT_R8G8_SNORM,
		"snorm8x4" => VK_FORMAT_R8G8B8A8_SNORM,
		"uint16x2" => VK_FORMAT_R16G16_UINT,
		"uint16x4" => VK_FORMAT_R16G16B16A16_UINT,
		"sint16x2" => VK_FORMAT_R16G16_SINT,
		"sint16x4" => VK_FORMAT_R16G16B16A16_SINT,
		"unorm16x2" => VK_FORMAT_R16G16_UNORM,
		"unorm16x4" => VK_FORMAT_R16G16B16A16_UNORM,
		"snorm16x2" => VK_FORMAT_R16G16_SNORM,
		"snorm16x4" => VK_FORMAT_R16G16B16A16_SNORM,
		"float16x2" => VK_FORMAT_R16G16_SFLOAT,
		"float16x4" => VK_FORMAT_R16G16B16A16_SFLOAT,
		"float32" => VK_FORMAT_R32_SFLOAT,
		"float32x2" => VK_FORMAT_R32G32_SFLOAT,
		"float32x3" => VK_FORMAT_R32G32B32_SFLOAT,
		"float32x4" => VK_FORMAT_R32G32B32A32_SFLOAT,
		"uint32" => VK_FORMAT_R32_UINT,
		"uint32x2" => VK_FORMAT_R32G32_UINT,
		"uint32x3" => VK_FORMAT_R32G32B32_UINT,
		"uint32x4" => VK_FORMAT_R32G32B32A32_UINT,
		"sint32" => VK_FORMAT_R32_SINT,
		"sint32x2" => VK_FORMAT_R32G32_SINT,
		"sint32x3" => VK_FORMAT_R32G32B32_SINT,
		"sint32x4" => VK_FORMAT_R32G32B32A32_SINT,
	};
}

export function inputRate(stepMode: GPUVertexStepMode): uint32 {
	return match (stepMode) {
		"vertex" => VK_VERTEX_INPUT_RATE_VERTEX,
		"instance" => VK_VERTEX_INPUT_RATE_INSTANCE,
	};
}
