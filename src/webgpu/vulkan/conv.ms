import {
	ACCESS_COLOR_ATTACHMENT_READ,
	ACCESS_DEPTH_STENCIL_ATTACHMENT_READ,
	ACCESS_HOST_READ,
	ACCESS_INDEX_READ,
	ACCESS_INDIRECT_COMMAND_READ,
	ACCESS_SHADER_READ,
	ACCESS_TRANSFER_READ,
	ACCESS_UNIFORM_READ,
	ACCESS_VERTEX_ATTRIBUTE_READ,
	ASPECT_COLOR,
	ASPECT_DEPTH,
	ASPECT_STENCIL,
	FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT,
	LAYOUT_COLOR_ATTACHMENT,
	LAYOUT_DEPTH_STENCIL_ATTACHMENT,
	LAYOUT_GENERAL,
	LAYOUT_PRESENT,
	LAYOUT_SHADER_READ_ONLY,
	LOAD_OP_CLEAR,
	LOAD_OP_LOAD,
	SHADER_STAGE_COMPUTE,
	SHADER_STAGE_FRAGMENT,
	SHADER_STAGE_VERTEX,
	STAGE_COLOR_ATTACHMENT_OUTPUT,
	STAGE_COMPUTE_SHADER,
	STAGE_DRAW_INDIRECT,
	STAGE_EARLY_FRAGMENT_TESTS,
	STAGE_FRAGMENT_SHADER,
	STAGE_HOST,
	STAGE_LATE_FRAGMENT_TESTS,
	STAGE_TRANSFER,
	STAGE_VERTEX_INPUT,
	STAGE_VERTEX_SHADER,
	STORE_OP_DONT_CARE,
	STORE_OP_STORE,
} from "./constants";
import { MemoryKind } from "./memory";
import { BufferRest, TextureRest } from "./tracker";
import {
	FORMAT_COUNT,
	GPUBlendFactor,
	GPUBlendOperation,
	GPUBufferUsage,
	GPUCompareFunction,
	GPUCullMode,
	GPUFrontFace,
	GPUIndexFormat,
	GPULoadOp,
	GPUPrimitiveTopology,
	GPUShaderStage,
	GPUStencilOperation,
	GPUStoreOp,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUVertexFormat,
	GPUVertexStepMode,
	addressModeNative,
	blendFactorNative,
	blendOperationNative,
	compareNative,
	nativeAt,
	stencilOperationNative,
	textureFormatFacts,
	topologyNative,
	vertexFormatNative,
} from "../types.ms";
import { hasFlag } from "../types/flags.ms";
import { stopOnMember } from "../types/stop.ms";

export {
	ACCESS_COLOR_ATTACHMENT_READ,
	ACCESS_COLOR_ATTACHMENT_WRITE,
	ACCESS_DEPTH_STENCIL_ATTACHMENT_READ,
	ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE,
	ACCESS_HOST_READ,
	ACCESS_INDEX_READ,
	ACCESS_INDIRECT_COMMAND_READ,
	ACCESS_SHADER_READ,
	ACCESS_SHADER_WRITE,
	ACCESS_TRANSFER_WRITE,
	ACCESS_UNIFORM_READ,
	ACCESS_VERTEX_ATTRIBUTE_READ,
	ASPECT_COLOR,
	ASPECT_DEPTH,
	ASPECT_STENCIL,
	DESCRIPTOR_SAMPLED_IMAGE,
	DESCRIPTOR_SAMPLER,
	DESCRIPTOR_STORAGE_BUFFER,
	DESCRIPTOR_STORAGE_IMAGE,
	DESCRIPTOR_UNIFORM_BUFFER_DYNAMIC,
	IMAGE_CREATE_CUBE_COMPATIBLE,
	IMAGE_TYPE_2D,
	IMAGE_TYPE_3D,
	LAYOUT_COLOR_ATTACHMENT,
	LAYOUT_DEPTH_STENCIL_ATTACHMENT,
	LAYOUT_DEPTH_STENCIL_READ_ONLY,
	LAYOUT_GENERAL,
	LAYOUT_PRESENT,
	LAYOUT_SHADER_READ_ONLY,
	LAYOUT_TRANSFER_DST,
	LOAD_OP_CLEAR,
	LOAD_OP_DONT_CARE,
	LOAD_OP_LOAD,
	QUERY_OCCLUSION,
	QUERY_TIMESTAMP,
	SHADER_STAGE_COMPUTE,
	SHADER_STAGE_FRAGMENT,
	SHADER_STAGE_VERTEX,
	STAGE_COLOR_ATTACHMENT_OUTPUT,
	STAGE_COMPUTE_SHADER,
	STAGE_DRAW_INDIRECT,
	STAGE_EARLY_FRAGMENT_TESTS,
	STAGE_FRAGMENT_SHADER,
	STAGE_HOST,
	STAGE_LATE_FRAGMENT_TESTS,
	STAGE_VERTEX_INPUT,
	STAGE_VERTEX_SHADER,
	STORE_OP_DONT_CARE,
	STORE_OP_STORE,
} from "./constants";

const FORMAT_D24_UNORM_S8_UINT: int32 = 129;
const FORMAT_D32_SFLOAT_S8_UINT: int32 = 130;

export struct FormatInfo {
	native: int32;
	texelBytes: int32;
	blockSide: int32;
	aspect: uint32;
	depth: boolean;
}

export function depthStencilNative(d24s8Features: uint32): int32 {
	return (d24s8Features & FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT) != 0
		? FORMAT_D24_UNORM_S8_UINT
		: FORMAT_D32_SFLOAT_S8_UINT;
}

export function d24s8Format(): int32 { return FORMAT_D24_UNORM_S8_UINT; }

const FORMATS: int32[] = [9, 16, 37, 43, 44, 50, 41, 42, 76, 83, 97, 95, 100, 103, 109, 107, 98, 64, 122, 124, 126, 0,
	133, 137, 139, 141, 145, 147, 151, 153, 155, 157];

export function formatInfo(format: GPUTextureFormat, depthStencil: int32, member: string): FormatInfo {
	const facts = textureFormatFacts(format, member, "vulkan");
	if (facts.stencil) { return { native: depthStencil, texelBytes: 0, blockSide: 1, aspect: ASPECT_DEPTH | ASPECT_STENCIL, depth: true }; }
	const native = nativeAt(FORMATS, FORMAT_COUNT, facts.index, "vulkan", "VkFormat");
	return { native: native, texelBytes: facts.blockBytes, blockSide: facts.blockSide, aspect: facts.depth ? ASPECT_DEPTH : ASPECT_COLOR, depth: facts.depth };
}

const TRANSFER_SRC: uint32 = 0x1;
const TRANSFER_DST: uint32 = 0x2;
const BUFFER_UNIFORM: uint32 = 0x10;
const BUFFER_STORAGE: uint32 = 0x20;
const BUFFER_INDEX: uint32 = 0x40;
const BUFFER_VERTEX: uint32 = 0x80;
const BUFFER_INDIRECT: uint32 = 0x100;
const IMAGE_SAMPLED: uint32 = 0x4;
const IMAGE_STORAGE: uint32 = 0x8;
const IMAGE_COLOR_ATTACHMENT: uint32 = 0x10;
const IMAGE_DEPTH_STENCIL_ATTACHMENT: uint32 = 0x20;
const IMAGE_TRANSIENT_ATTACHMENT: uint32 = 0x40;

export function bufferUsageFlags(usage: int32): uint32 {
	let flags: uint32 = TRANSFER_DST;
	if (hasFlag(usage, GPUBufferUsage.COPY_SRC as int32)) { flags |= TRANSFER_SRC; }
	if (hasFlag(usage, GPUBufferUsage.UNIFORM as int32)) { flags |= BUFFER_UNIFORM; }
	if (
		hasFlag(usage, GPUBufferUsage.STORAGE as int32) ||
		hasFlag(usage, GPUBufferUsage.QUERY_RESOLVE as int32)
	) {
		flags |= BUFFER_STORAGE;
	}
	if (hasFlag(usage, GPUBufferUsage.INDEX as int32)) { flags |= BUFFER_INDEX; }
	if (hasFlag(usage, GPUBufferUsage.VERTEX as int32)) { flags |= BUFFER_VERTEX; }
	if (hasFlag(usage, GPUBufferUsage.INDIRECT as int32)) { flags |= BUFFER_INDIRECT; }
	return flags;
}

export function imageUsageBits(usage: int32, depth: boolean): uint32 {
	let flags: uint32 = 0;
	if (hasFlag(usage, GPUTextureUsage.COPY_SRC as int32)) { flags |= TRANSFER_SRC; }
	if (hasFlag(usage, GPUTextureUsage.COPY_DST as int32)) { flags |= TRANSFER_DST; }
	if (hasFlag(usage, GPUTextureUsage.TEXTURE_BINDING as int32)) { flags |= IMAGE_SAMPLED; }
	if (hasFlag(usage, GPUTextureUsage.STORAGE_BINDING as int32)) { flags |= IMAGE_STORAGE; }
	if (hasFlag(usage, GPUTextureUsage.RENDER_ATTACHMENT as int32)) {
		flags |= depth ? IMAGE_DEPTH_STENCIL_ATTACHMENT : IMAGE_COLOR_ATTACHMENT;
	}
	if (hasFlag(usage, GPUTextureUsage.TRANSIENT_ATTACHMENT as int32)) {
		flags |= IMAGE_TRANSIENT_ATTACHMENT;
	}
	return flags;
}

export function imageUsageFlags(usage: int32, depth: boolean): uint32 {
	const flags = imageUsageBits(usage, depth);
	return hasFlag(usage, GPUTextureUsage.TRANSIENT_ATTACHMENT as int32) ? flags : flags | TRANSFER_DST;
}

export function bufferMemoryKind(usage: int32): MemoryKind {
	if (hasFlag(usage, GPUBufferUsage.MAP_READ as int32)) { return MemoryKind.ReadMappable; }
	if (hasFlag(usage, GPUBufferUsage.MAP_WRITE as int32)) { return MemoryKind.WriteMappable; }
	return MemoryKind.DeviceLocal;
}

export function bufferRest(usage: int32): BufferRest {
	const shader = hasFlag(usage, GPUBufferUsage.UNIFORM as int32) || hasFlag(usage, GPUBufferUsage.STORAGE as int32);
	let stages: uint32 = 0;
	let access: uint32 = 0;
	if (hasFlag(usage, GPUBufferUsage.INDIRECT as int32)) {
		stages |= STAGE_DRAW_INDIRECT;
		access |= ACCESS_INDIRECT_COMMAND_READ;
	}
	if (hasFlag(usage, GPUBufferUsage.INDEX as int32) || hasFlag(usage, GPUBufferUsage.VERTEX as int32)) {
		stages |= STAGE_VERTEX_INPUT;
	}
	if (hasFlag(usage, GPUBufferUsage.INDEX as int32)) { access |= ACCESS_INDEX_READ; }
	if (hasFlag(usage, GPUBufferUsage.VERTEX as int32)) { access |= ACCESS_VERTEX_ATTRIBUTE_READ; }
	if (shader) { stages |= STAGE_VERTEX_SHADER | STAGE_FRAGMENT_SHADER | STAGE_COMPUTE_SHADER; }
	if (hasFlag(usage, GPUBufferUsage.UNIFORM as int32)) { access |= ACCESS_UNIFORM_READ; }
	if (hasFlag(usage, GPUBufferUsage.STORAGE as int32)) { access |= ACCESS_SHADER_READ; }
	if (hasFlag(usage, GPUBufferUsage.MAP_READ as int32)) {
		stages |= STAGE_HOST;
		access |= ACCESS_HOST_READ;
	}
	if (hasFlag(usage, GPUBufferUsage.COPY_SRC as int32) || hasFlag(usage, GPUBufferUsage.COPY_DST as int32)) {
		stages |= STAGE_TRANSFER;
	}
	if (hasFlag(usage, GPUBufferUsage.COPY_SRC as int32)) { access |= ACCESS_TRANSFER_READ; }
	return { stages: stages, access: access };
}

export function textureRest(usage: int32, aspect: uint32): TextureRest {
	const depth = aspect != ASPECT_COLOR;
	const shader = hasFlag(usage, GPUTextureUsage.TEXTURE_BINDING as int32) || hasFlag(usage, GPUTextureUsage.STORAGE_BINDING as int32);
	const attachment = hasFlag(usage, GPUTextureUsage.RENDER_ATTACHMENT as int32);
	let stages: uint32 = 0;
	let access: uint32 = 0;
	if (shader) {
		stages |= STAGE_VERTEX_SHADER | STAGE_FRAGMENT_SHADER | STAGE_COMPUTE_SHADER;
		access |= ACCESS_SHADER_READ;
	}
	if (attachment && depth) {
		stages |= STAGE_EARLY_FRAGMENT_TESTS | STAGE_LATE_FRAGMENT_TESTS;
		access |= ACCESS_DEPTH_STENCIL_ATTACHMENT_READ;
	}
	if (attachment && !depth) {
		stages |= STAGE_COLOR_ATTACHMENT_OUTPUT;
		access |= ACCESS_COLOR_ATTACHMENT_READ;
	}
	if (hasFlag(usage, GPUTextureUsage.COPY_SRC as int32) || hasFlag(usage, GPUTextureUsage.COPY_DST as int32)) {
		stages |= STAGE_TRANSFER;
	}
	if (hasFlag(usage, GPUTextureUsage.COPY_SRC as int32)) { access |= ACCESS_TRANSFER_READ; }
	let layout = LAYOUT_GENERAL;
	if (hasFlag(usage, GPUTextureUsage.TEXTURE_BINDING as int32)) {
		layout = LAYOUT_SHADER_READ_ONLY;
	} else if (attachment) {
		layout = depth ? LAYOUT_DEPTH_STENCIL_ATTACHMENT : LAYOUT_COLOR_ATTACHMENT;
	}
	return { stages: stages, access: access, layout: layout, aspect: aspect };
}

export function swapchainRest(): TextureRest {
	return { stages: STAGE_COLOR_ATTACHMENT_OUTPUT, access: 0, layout: LAYOUT_PRESENT, aspect: ASPECT_COLOR };
}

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

export function cubeCompatible(volume: boolean, width: int32, height: int32, layers: int32, samples: int32): boolean {
	return !volume && width == height && layers >= 6 && samples == 1;
}

export function viewType(dimension: string): int32 {
	return match (dimension) {
		"2d" => 1,
		"3d" => 2,
		"cube" => 3,
		"2d-array" => 5,
		"cube-array" => 6,
		_ => stopOnMember("vulkan", "GPUTextureViewDescriptor.dimension", dimension),
	};
}

export function filter(mode: string, member: string): int32 {
	return match (mode) {
		"" | "nearest" => 0,
		"linear" => 1,
		_ => stopOnMember("vulkan", member, mode),
	};
}

const ADDRESS_MODES: int32[] = [2, 0, 1];

export function addressMode(mode: string, member: string): int32 { return addressModeNative(ADDRESS_MODES, mode, member, "vulkan"); }

const COMPARE_OPS: int32[] = [0, 1, 2, 3, 4, 5, 6, 7];

export function compareOp(compare: string | null, member: string): int32 {
	if (compare == null) { return -1; }
	return compareNative(COMPARE_OPS, compare, member, "vulkan");
}

export function rowLength(bytesPerRow: int32, texelBytes: int32): uint32 {
	return (bytesPerRow / texelBytes) as uint32;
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

const TOPOLOGIES: int32[] = [0, 1, TOPOLOGY_LINE_STRIP as int32, 3, TOPOLOGY_TRIANGLE_STRIP as int32];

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
