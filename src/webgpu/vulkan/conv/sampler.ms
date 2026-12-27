import { GPUAddressMode, GPUCompareFunction, GPUFilterMode } from "../../types.ms";

@include("vulkan/vulkan_core.h");
extern const VK_FILTER_NEAREST: int32;
extern const VK_FILTER_LINEAR: int32;
extern const VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE: int32;
extern const VK_SAMPLER_ADDRESS_MODE_REPEAT: int32;
extern const VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT: int32;
extern const VK_COMPARE_OP_NEVER: int32;
extern const VK_COMPARE_OP_LESS: int32;
extern const VK_COMPARE_OP_EQUAL: int32;
extern const VK_COMPARE_OP_LESS_OR_EQUAL: int32;
extern const VK_COMPARE_OP_GREATER: int32;
extern const VK_COMPARE_OP_NOT_EQUAL: int32;
extern const VK_COMPARE_OP_GREATER_OR_EQUAL: int32;
extern const VK_COMPARE_OP_ALWAYS: int32;

export function filter(mode: GPUFilterMode): int32 {
	return match (mode) {
		"nearest" => VK_FILTER_NEAREST,
		"linear" => VK_FILTER_LINEAR,
	};
}

export function addressMode(mode: GPUAddressMode): int32 {
	return match (mode) {
		"clamp-to-edge" => VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
		"repeat" => VK_SAMPLER_ADDRESS_MODE_REPEAT,
		"mirror-repeat" => VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT,
	};
}

export function compareOp(compare: GPUCompareFunction): int32 {
	return match (compare) {
		"never" => VK_COMPARE_OP_NEVER,
		"less" => VK_COMPARE_OP_LESS,
		"equal" => VK_COMPARE_OP_EQUAL,
		"less-equal" => VK_COMPARE_OP_LESS_OR_EQUAL,
		"greater" => VK_COMPARE_OP_GREATER,
		"not-equal" => VK_COMPARE_OP_NOT_EQUAL,
		"greater-equal" => VK_COMPARE_OP_GREATER_OR_EQUAL,
		"always" => VK_COMPARE_OP_ALWAYS,
	};
}
