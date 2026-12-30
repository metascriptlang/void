export type GPUTextureFormat =
	| "r8unorm"
	| "rg8unorm"
	| "rgba8unorm"
	| "rgba8unorm-srgb"
	| "bgra8unorm"
	| "bgra8unorm-srgb"
	| "rgba8uint"
	| "rgba8sint"
	| "r16float"
	| "rg16float"
	| "rgba16float"
	| "rgba16uint"
	| "r32float"
	| "rg32float"
	| "rgba32float"
	| "rgba32uint"
	| "r32uint"
	| "rgb10a2unorm"
	| "rg11b10ufloat"
	| "depth16unorm"
	| "depth32float"
	| "depth24plus-stencil8"
	| "bc1-rgba-unorm"
	| "bc3-rgba-unorm"
	| "bc4-r-unorm"
	| "bc5-rg-unorm"
	| "bc7-rgba-unorm"
	| "etc2-rgb8unorm"
	| "etc2-rgba8unorm"
	| "eac-r11unorm"
	| "eac-rg11unorm"
	| "astc-4x4-unorm";
export type GPUTextureSampleType = "float" | "unfilterable-float" | "depth" | "sint" | "uint";
export type GPUSamplerBindingType = "filtering" | "non-filtering" | "comparison";
export type GPUBufferMapState = "unmapped" | "pending" | "mapped";
export type GPULoadOp = "load" | "clear";
export type GPUStoreOp = "store" | "discard";
export type GPUCompareFunction =
	| "never"
	| "less"
	| "equal"
	| "less-equal"
	| "greater"
	| "not-equal"
	| "greater-equal"
	| "always";
export type GPUCullMode = "none" | "front" | "back";
export type GPUFrontFace = "ccw" | "cw";
// wgpu's PolygonMode, native only: "line" needs the "polygon-mode-line" feature.
export type GPUPolygonMode = "fill" | "line";
export type GPUPrimitiveTopology =
	| "point-list"
	| "line-list"
	| "line-strip"
	| "triangle-list"
	| "triangle-strip";
export type GPUStencilOperation =
	| "keep"
	| "zero"
	| "replace"
	| "invert"
	| "increment-clamp"
	| "decrement-clamp"
	| "increment-wrap"
	| "decrement-wrap";
export type GPUTextureDimension = "2d" | "3d";
export type GPUTextureViewDimension = "2d" | "2d-array" | "cube" | "cube-array" | "3d";
export type GPUMipmapFilterMode = "nearest" | "linear";
export type GPUIndexFormat = "uint16" | "uint32";
export type GPUBlendFactor =
	| "zero"
	| "one"
	| "src"
	| "one-minus-src"
	| "src-alpha"
	| "one-minus-src-alpha"
	| "dst"
	| "one-minus-dst"
	| "dst-alpha"
	| "one-minus-dst-alpha"
	| "src-alpha-saturated"
	| "constant"
	| "one-minus-constant";
export type GPUBlendOperation = "add" | "subtract" | "reverse-subtract" | "min" | "max";
export type GPUVertexFormat =
	| "uint8x2"
	| "uint8x4"
	| "sint8x2"
	| "sint8x4"
	| "unorm8x2"
	| "unorm8x4"
	| "snorm8x2"
	| "snorm8x4"
	| "uint16x2"
	| "uint16x4"
	| "sint16x2"
	| "sint16x4"
	| "unorm16x2"
	| "unorm16x4"
	| "snorm16x2"
	| "snorm16x4"
	| "float16x2"
	| "float16x4"
	| "float32"
	| "float32x2"
	| "float32x3"
	| "float32x4"
	| "uint32"
	| "uint32x2"
	| "uint32x3"
	| "uint32x4"
	| "sint32"
	| "sint32x2"
	| "sint32x3"
	| "sint32x4";
export type GPUVertexStepMode = "vertex" | "instance";
// What a vertex format hands the shader once fetched (WebGPU "vertex formats" table): unorm,
// snorm and float formats arrive as float, uintN as u32, sintN as i32.
export type GPUVertexBaseType = "float" | "uint" | "sint";
export type GPUFilterMode = "nearest" | "linear";
export type GPUAddressMode = "clamp-to-edge" | "repeat" | "mirror-repeat";
export type GPUQueryType = "occlusion" | "timestamp";
export type GPUFeatureName =
	| "timestamp-query"
	| "texture-compression-bc"
	| "texture-compression-etc2"
	| "texture-compression-astc"
	| "depth32float-stencil8"
	| "depth-clip-control"
	| "float32-filterable"
	| "float32-blendable"
	| "rg11b10ufloat-renderable"
	| "bgra8unorm-storage"
	| "indirect-first-instance"
	| "shader-f16"
	| "dual-source-blending"
	| "polygon-mode-line";
export type GPUBackend = "d3d12" | "metal" | "vulkan" | "glcore" | "gles3" | "webgpu" | "cpu" | "dummy";

// A shader module carries one stage's source per entry, compiled for the backend this build
// targets, and the reflection that maps a WebGPU binding to the backend's register or name.
export type GPUShaderBindingKind =
	| "uniform"
	| "texture"
	| "sampler"
	| "storage-buffer"
	| "storage-texture";
export type GPUBufferBindingType = "uniform" | "storage" | "read-only-storage";
export type GPUStorageTextureAccess = "write-only" | "read-only" | "read-write";
