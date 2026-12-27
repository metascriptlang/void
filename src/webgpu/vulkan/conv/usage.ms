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
	LAYOUT_COLOR_ATTACHMENT,
	LAYOUT_DEPTH_STENCIL_ATTACHMENT,
	LAYOUT_GENERAL,
	LAYOUT_PRESENT,
	LAYOUT_SHADER_READ_ONLY,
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
} from "../constants";
import { MemoryKind } from "../memory";
import { BufferRest, TextureRest } from "../tracker";
import { GPUBufferUsage, GPUTextureUsage } from "../../types.ms";
import { hasFlag } from "../../types/flags.ms";

@include("vulkan/vulkan_core.h");
extern const TRANSFER_SRC: uint32 from "VK_BUFFER_USAGE_TRANSFER_SRC_BIT";
extern const TRANSFER_DST: uint32 from "VK_BUFFER_USAGE_TRANSFER_DST_BIT";
extern const BUFFER_UNIFORM: uint32 from "VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT";
extern const BUFFER_STORAGE: uint32 from "VK_BUFFER_USAGE_STORAGE_BUFFER_BIT";
extern const BUFFER_INDEX: uint32 from "VK_BUFFER_USAGE_INDEX_BUFFER_BIT";
extern const BUFFER_VERTEX: uint32 from "VK_BUFFER_USAGE_VERTEX_BUFFER_BIT";
extern const BUFFER_INDIRECT: uint32 from "VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT";
extern const IMAGE_SAMPLED: uint32 from "VK_IMAGE_USAGE_SAMPLED_BIT";
extern const IMAGE_STORAGE: uint32 from "VK_IMAGE_USAGE_STORAGE_BIT";
extern const IMAGE_COLOR_ATTACHMENT: uint32 from "VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT";
extern const IMAGE_DEPTH_STENCIL_ATTACHMENT: uint32
	from "VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT";
extern const IMAGE_TRANSIENT_ATTACHMENT: uint32 from "VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT";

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
	if (hasFlag(usage, GPUTextureUsage.TRANSIENT_ATTACHMENT as int32)) { return flags; }
	return flags | TRANSFER_DST;
}

export function bufferMemoryKind(usage: int32): MemoryKind {
	if (hasFlag(usage, GPUBufferUsage.MAP_READ as int32)) { return MemoryKind.ReadMappable; }
	if (hasFlag(usage, GPUBufferUsage.MAP_WRITE as int32)) { return MemoryKind.WriteMappable; }
	return MemoryKind.DeviceLocal;
}

export function bufferRest(usage: int32): BufferRest {
	const shader = hasFlag(usage, GPUBufferUsage.UNIFORM as int32) ||
		hasFlag(usage, GPUBufferUsage.STORAGE as int32);
	let stages: uint32 = 0;
	let access: uint32 = 0;
	if (hasFlag(usage, GPUBufferUsage.INDIRECT as int32)) {
		stages |= STAGE_DRAW_INDIRECT;
		access |= ACCESS_INDIRECT_COMMAND_READ;
	}
	if (
		hasFlag(usage, GPUBufferUsage.INDEX as int32) ||
		hasFlag(usage, GPUBufferUsage.VERTEX as int32)
	) {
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
	if (
		hasFlag(usage, GPUBufferUsage.COPY_SRC as int32) ||
		hasFlag(usage, GPUBufferUsage.COPY_DST as int32)
	) {
		stages |= STAGE_TRANSFER;
	}
	if (hasFlag(usage, GPUBufferUsage.COPY_SRC as int32)) { access |= ACCESS_TRANSFER_READ; }
	return { stages: stages, access: access };
}

export function textureRest(usage: int32, aspect: uint32): TextureRest {
	const depth = aspect != ASPECT_COLOR;
	const shader = hasFlag(usage, GPUTextureUsage.TEXTURE_BINDING as int32) ||
		hasFlag(usage, GPUTextureUsage.STORAGE_BINDING as int32);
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
	if (
		hasFlag(usage, GPUTextureUsage.COPY_SRC as int32) ||
		hasFlag(usage, GPUTextureUsage.COPY_DST as int32)
	) {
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
	return {
		stages: STAGE_COLOR_ATTACHMENT_OUTPUT,
		access: 0,
		layout: LAYOUT_PRESENT,
		aspect: ASPECT_COLOR,
	};
}
