export const GPU_MAX_COLOR_ATTACHMENTS: int32 = 4;
export const GPU_MAX_VERTEX_BUFFERS: int32 = 2;
export const GPU_MAX_VERTEX_ATTRIBUTES: int32 = 16;
export const GPU_MAX_STAGE_BINDINGS: int32 = 16;
export const GPU_MAX_BIND_GROUP_ENTRIES: int32 = 64;
export const GPU_MAX_DYNAMIC_OFFSETS: int32 = 16;
export const GPU_MAX_UNIFORM_BLOCKS: int32 = 8;
// sokol_gfx.h SG_MAX_*_BINDSLOTS per shader: 8 uniform blocks, 32 views, 12 samplers, 32
// texture-sampler pairs.
export const GPU_MAX_SHADER_BINDINGS: int32 = 84;
// The MSL buffer slot of the storage binding sizes, in bytes and indexed by each binding's own
// buffer slot: Metal binds a pointer, so MSL reads a runtime array's length from here (Tint's
// array_length_from_uniform). Below the vertex buffers, above every storage slot.
export const GPU_MSL_LENGTHS_SLOT: int32 = 22;
export const GPU_MAX_ANISOTROPY: int32 = 16;
export const GPU_UNIFORM_GROUP = 0;
export const GPU_RESOURCE_GROUP = 1;

export enum DeviceLoss { None, Recover, Fatal }

export enum GPUBufferUsage {
	MAP_READ = 0x1,
	MAP_WRITE = 0x2,
	COPY_SRC = 0x4,
	COPY_DST = 0x8,
	INDEX = 0x10,
	VERTEX = 0x20,
	UNIFORM = 0x40,
	STORAGE = 0x80,
	INDIRECT = 0x100,
	QUERY_RESOLVE = 0x200,
}

export enum GPUMapMode {
	READ = 0x1,
	WRITE = 0x2,
}

export enum GPUTextureUsage {
	COPY_SRC = 0x1,
	COPY_DST = 0x2,
	TEXTURE_BINDING = 0x4,
	STORAGE_BINDING = 0x8,
	RENDER_ATTACHMENT = 0x10,
	TRANSIENT_ATTACHMENT = 0x20,
}

export enum GPUShaderStage {
	VERTEX = 0x1,
	FRAGMENT = 0x2,
	COMPUTE = 0x4,
}

export enum GPUColorWrite {
	RED = 0x1,
	GREEN = 0x2,
	BLUE = 0x4,
	ALPHA = 0x8,
	ALL = 0xF,
}

export const DUMMY_SAMPLER_BINDING: int32 = -1;

// GLSL ES 3.00 has no textureQueryLevels: a program that counts a texture pair's levels reads
// the int uniform named the pair's nativeName plus this suffix, which the GL backend sets to the
// bound view's mip count (Tint's texture_builtins_from_uniform, filled by Dawn's GL backend).
export const GL_LEVELS_SUFFIX = "_levels";
// The same for a multisampled pair's sample count: GLSL 4.30 has no textureSamples without
// GL_ARB_shader_texture_image_samples, and Dawn's GL backend fills it from the same uniform buffer.
export const GL_SAMPLES_SUFFIX = "_samples";
// GL counts a target's rows from the bottom, WebGPU from the top. A pass into a texture turns the
// picture, so a texture's first row is its top one on every backend, and a pass onto the canvas does
// not; this vec4 uniform, set by the GL backend for each program and pass, tells the program which:
// x is 1 on the canvas and -1 in a texture, y the canvas's height and 0 in a texture. ANGLE turns by
// such a uniform (translator DriverUniform.cpp flipXY); Dawn and naga turn every pass and blit the
// canvas back.
export const GL_TARGET_ROWS = "targetRows";
export const UNLIMITED_UNIFORM_BYTES: int64 = 0x7FFFFFFF;
export const GPU_NO_QUERY_INDEX = -1;
export const GPU_DRAW_INDEXED_INDIRECT_STRIDE = 20;
