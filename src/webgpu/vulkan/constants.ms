export const STAGE_DRAW_INDIRECT: uint32 = 0x2;
export const STAGE_VERTEX_INPUT: uint32 = 0x4;
export const STAGE_VERTEX_SHADER: uint32 = 0x8;
export const STAGE_FRAGMENT_SHADER: uint32 = 0x80;
export const STAGE_EARLY_FRAGMENT_TESTS: uint32 = 0x100;
export const STAGE_LATE_FRAGMENT_TESTS: uint32 = 0x200;
export const STAGE_COLOR_ATTACHMENT_OUTPUT: uint32 = 0x400;
export const STAGE_COMPUTE_SHADER: uint32 = 0x800;
export const STAGE_TRANSFER: uint32 = 0x1000;
export const STAGE_HOST: uint32 = 0x4000;

export const ACCESS_INDIRECT_COMMAND_READ: uint32 = 0x1;
export const ACCESS_INDEX_READ: uint32 = 0x2;
export const ACCESS_VERTEX_ATTRIBUTE_READ: uint32 = 0x4;
export const ACCESS_UNIFORM_READ: uint32 = 0x8;
export const ACCESS_SHADER_READ: uint32 = 0x20;
export const ACCESS_SHADER_WRITE: uint32 = 0x40;
export const ACCESS_COLOR_ATTACHMENT_READ: uint32 = 0x80;
export const ACCESS_COLOR_ATTACHMENT_WRITE: uint32 = 0x100;
export const ACCESS_DEPTH_STENCIL_ATTACHMENT_READ: uint32 = 0x200;
export const ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE: uint32 = 0x400;
export const ACCESS_TRANSFER_READ: uint32 = 0x800;
export const ACCESS_TRANSFER_WRITE: uint32 = 0x1000;
export const ACCESS_HOST_READ: uint32 = 0x2000;

export const LAYOUT_UNDEFINED: int32 = 0;
export const LAYOUT_GENERAL: int32 = 1;
export const LAYOUT_COLOR_ATTACHMENT: int32 = 2;
export const LAYOUT_DEPTH_STENCIL_ATTACHMENT: int32 = 3;
export const LAYOUT_DEPTH_STENCIL_READ_ONLY: int32 = 4;
export const LAYOUT_SHADER_READ_ONLY: int32 = 5;
export const LAYOUT_TRANSFER_SRC: int32 = 6;
export const LAYOUT_TRANSFER_DST: int32 = 7;
export const LAYOUT_PRESENT: int32 = 1000001002;

export const LOAD_OP_LOAD: uint32 = 0;
export const LOAD_OP_CLEAR: uint32 = 1;
export const LOAD_OP_DONT_CARE: uint32 = 2;

export const STORE_OP_STORE: uint32 = 0;
export const STORE_OP_DONT_CARE: uint32 = 1;

export const QUERY_OCCLUSION: uint32 = 0;
export const QUERY_TIMESTAMP: uint32 = 2;

export const ASPECT_COLOR: uint32 = 0x1;
export const ASPECT_DEPTH: uint32 = 0x2;
export const ASPECT_STENCIL: uint32 = 0x4;

export const IMAGE_TYPE_2D: int32 = 1;
export const IMAGE_TYPE_3D: int32 = 2;
export const IMAGE_CREATE_CUBE_COMPATIBLE: uint32 = 0x10;

export const FORMAT_FEATURE_COLOR_ATTACHMENT: uint32 = 0x80;
export const FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND: uint32 = 0x100;
export const FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT: uint32 = 0x200;
export const FORMAT_FEATURE_FILTER_LINEAR: uint32 = 0x1000;

export const SHADER_STAGE_VERTEX: uint32 = 0x1;
export const SHADER_STAGE_FRAGMENT: uint32 = 0x10;
export const SHADER_STAGE_COMPUTE: uint32 = 0x20;

export const DESCRIPTOR_SAMPLER: uint32 = 0;
export const DESCRIPTOR_SAMPLED_IMAGE: uint32 = 2;
export const DESCRIPTOR_STORAGE_IMAGE: uint32 = 3;
export const DESCRIPTOR_STORAGE_BUFFER: uint32 = 7;
export const DESCRIPTOR_UNIFORM_BUFFER_DYNAMIC: uint32 = 8;
