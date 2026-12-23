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
	GPUCompareFunction,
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
	blendFactorNative,
	blendOperationNative,
	compareNative,
	stencilOperationNative,
	topologyNative,
	vertexFormatNative,
} from "../../types.ms";
import { hasFlag } from "../../types/flags.ms";
import { stopOnMember } from "../../types/stop.ms";
import { COMPARE_OPS } from "./sampler";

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

export const INPUT_RATE_VERTEX: uint32 = 0;
export const INPUT_RATE_INSTANCE: uint32 = 1;
export const TOPOLOGY_LINE_STRIP: uint32 = 2;
export const TOPOLOGY_TRIANGLE_STRIP: uint32 = 4;
const BLEND_ZERO: int32 = 0;
const BLEND_ONE: int32 = 1;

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

const TOPOLOGIES: int32[] = [
	0,
	1,
	TOPOLOGY_LINE_STRIP as int32,
	3,
	TOPOLOGY_TRIANGLE_STRIP as int32,
];

export function topology(value: GPUPrimitiveTopology | null): uint32 {
	return topologyNative(TOPOLOGIES, value, "primitive.topology", "vulkan") as uint32;
}

export function indexType(format: GPUIndexFormat, member: string): int32 {
	const name: string = format;
	return match (name) {
		"uint16" => 0,
		"uint32" => 1,
		_ => stopOnMember("vulkan", member, name),
	};
}

export function cullMode(cull: GPUCullMode | null): uint32 {
	const name: string = cull ?? "none";
	return match (name) {
		"none" => 0,
		"front" => 1,
		"back" => 2,
		_ => stopOnMember("vulkan", "primitive.cullMode", name),
	};
}

export function frontFace(face: GPUFrontFace | null): uint32 {
	const name: string = face ?? "ccw";
	return match (name) {
		"ccw" => 0,
		"cw" => 1,
		_ => stopOnMember("vulkan", "primitive.frontFace", name),
	};
}

export function pipelineCompare(compare: GPUCompareFunction | null, member: string): uint32 {
	return compareNative(COMPARE_OPS, compare, member, "vulkan") as uint32;
}

const STENCIL_OPS: int32[] = [0, 1, 2, 5, 3, 4, 6, 7];

export function stencilOp(op: GPUStencilOperation, member: string): uint32 {
	return stencilOperationNative(STENCIL_OPS, op, member, "vulkan") as uint32;
}

const BLEND_FACTORS: int32[] = [BLEND_ZERO, BLEND_ONE, 2, 3, 6, 7, 4, 5, 8, 9, 14, 10, 11];

export function sourceFactor(factor: GPUBlendFactor | null, member: string): uint32 {
	return blendFactorNative(BLEND_FACTORS, factor, member, "vulkan") as uint32;
}

export function destinationFactor(factor: GPUBlendFactor | null, member: string): uint32 {
	if (factor == null) { return BLEND_ZERO as uint32; }
	return sourceFactor(factor, member);
}

const BLEND_OPS: int32[] = [0, 1, 2, 3, 4];

export function blendOp(operation: GPUBlendOperation, member: string): uint32 {
	return blendOperationNative(BLEND_OPS, operation, member, "vulkan") as uint32;
}

const VERTEX_FORMATS: int32[] = [
	20, 41, 21, 42, 16, 37, 17, 38,
	81, 95, 82, 96, 77, 91, 78, 92, 83, 97,
	100, 103, 106, 109, 98, 101, 104, 107, 99, 102, 105, 108,
];

export function vertexFormat(format: GPUVertexFormat, member: string): uint32 {
	return vertexFormatNative(VERTEX_FORMATS, format, member, "vulkan") as uint32;
}

export function inputRate(stepMode: GPUVertexStepMode | null, member: string): uint32 {
	const name: string = stepMode ?? "vertex";
	return match (name) {
		"vertex" => INPUT_RATE_VERTEX,
		"instance" => INPUT_RATE_INSTANCE,
		_ => stopOnMember("vulkan", member, name),
	};
}
