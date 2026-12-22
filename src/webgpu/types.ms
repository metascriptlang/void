// Void's WebGPU-shaped API: names and fields as WebGPU spells them, docs/GPU.md.
// A handle is a pool id with sokol's encoding (slot index + generation); 0 is invalid.
// A fixed array field holds up to the limit Void uses; trailing entries stay zero and are unused.

export struct GPUBuffer { id: uint32; }
export struct GPUTexture { id: uint32; }
export struct GPUTextureView { id: uint32; }
export struct GPUSampler { id: uint32; }
export struct GPUShaderModule { id: uint32; }
export struct GPURenderPipeline { id: uint32; }
export struct GPUComputePipeline { id: uint32; }
export struct GPUBindGroupLayout { id: uint32; }
export struct GPUBindGroup { id: uint32; }
export struct GPUQueue { id: uint32; }
export struct GPUDevice { id: uint32; queue: GPUQueue; }
export struct GPUCommandEncoder { id: uint32; }
export struct GPUCommandBuffer { id: uint32; }
export struct GPURenderPassEncoder { id: uint32; }
export struct GPUComputePassEncoder { id: uint32; }
export struct GPUQuerySet { id: uint32; }

export const GPU_MAX_COLOR_ATTACHMENTS: int32 = 4;
export const GPU_MAX_VERTEX_BUFFERS: int32 = 2;
export const GPU_MAX_VERTEX_ATTRIBUTES: int32 = 16;
export const GPU_MAX_STAGE_BINDINGS: int32 = 16;
export const GPU_MAX_BIND_GROUP_ENTRIES: int32 = 64;
export const GPU_MAX_DYNAMIC_OFFSETS: int32 = 16;
export const GPU_MAX_UNIFORM_BLOCKS: int32 = 8;
// sokol_gfx.h SG_MAX_*_BINDSLOTS per shader: 8 uniform blocks, 32 views, 12 samplers, 32 texture-sampler pairs.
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
export type GPUPrimitiveTopology = "point-list" | "line-list" | "line-strip" | "triangle-list" | "triangle-strip";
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
export type GPUBackend = "d3d12" | "metal" | "vulkan" | "glcore" | "gles3" | "webgpu" | "dummy";

export function vertexFormatSize(format: GPUVertexFormat): int32 {
	return match (format) {
		"uint8x2" | "sint8x2" | "unorm8x2" | "snorm8x2" => 2,
		"uint8x4" | "sint8x4" | "unorm8x4" | "snorm8x4" => 4,
		"uint16x2" | "sint16x2" | "unorm16x2" | "snorm16x2" | "float16x2" => 4,
		"uint16x4" | "sint16x4" | "unorm16x4" | "snorm16x4" | "float16x4" => 8,
		"float32" | "uint32" | "sint32" => 4,
		"float32x2" | "uint32x2" | "sint32x2" => 8,
		"float32x3" | "uint32x3" | "sint32x3" => 12,
		"float32x4" | "uint32x4" | "sint32x4" => 16,
	};
}

export function vertexFormatBaseType(format: GPUVertexFormat): GPUVertexBaseType {
	return match (format) {
		"uint8x2" | "uint8x4" | "uint16x2" | "uint16x4" | "uint32" | "uint32x2" | "uint32x3" | "uint32x4" => "uint" as GPUVertexBaseType,
		"sint8x2" | "sint8x4" | "sint16x2" | "sint16x4" | "sint32" | "sint32x2" | "sint32x3" | "sint32x4" => "sint" as GPUVertexBaseType,
		"unorm8x2" | "unorm8x4" | "snorm8x2" | "snorm8x4" | "unorm16x2" | "unorm16x4" | "snorm16x2" | "snorm16x4" |
			"float16x2" | "float16x4" | "float32" | "float32x2" | "float32x3" | "float32x4" => "float" as GPUVertexBaseType,
	};
}

export struct GPUColor { r: float64; g: float64; b: float64; a: float64; }
export struct GPUExtent3D { width: int32; height: int32; depthOrArrayLayers: int32; }

export struct GPUBufferDescriptor {
	label: string | null;
	size: int64;
	usage: int32;
	transient: boolean;
}

export struct GPUTextureDescriptor {
	label: string | null;
	size: GPUExtent3D;
	format: GPUTextureFormat;
	usage: int32;
	sampleCount: int32;
	dimension: GPUTextureDimension | null;
	mipLevelCount: int32;
	textureBindingViewDimension: GPUTextureViewDimension | null;
}

export struct GPUTextureViewDescriptor {
	label: string | null;
	dimension: GPUTextureViewDimension | null;
	baseMipLevel: int32;
	mipLevelCount: int32;
	baseArrayLayer: int32;
	arrayLayerCount: int32;
}

export struct GPUSamplerDescriptor {
	label: string | null;
	addressModeU: GPUAddressMode | null;
	addressModeV: GPUAddressMode | null;
	addressModeW: GPUAddressMode | null;
	magFilter: GPUFilterMode | null;
	minFilter: GPUFilterMode | null;
	mipmapFilter: GPUMipmapFilterMode | null;
	lodMinClamp: float32;
	lodMaxClamp: float32;
	compare: GPUCompareFunction | null;
	maxAnisotropy: int32;
}

// A shader module carries one stage's source per entry, compiled for the backend this build
// targets, and the reflection that maps a WebGPU binding to the backend's register or name.
export type GPUShaderBindingKind = "uniform" | "texture" | "sampler" | "storage-buffer" | "storage-texture";
export type GPUBufferBindingType = "uniform" | "storage" | "read-only-storage";
export type GPUStorageTextureAccess = "write-only" | "read-only" | "read-write";

export const DUMMY_SAMPLER_BINDING: int32 = -1;

// GLSL ES 3.00 has no textureQueryLevels: a program that counts a texture pair's levels reads
// the int uniform named the pair's nativeName plus this suffix, which the GL backend sets to the
// bound view's mip count (Tint's texture_builtins_from_uniform, filled by Dawn's GL backend).
export const GL_LEVELS_SUFFIX = "_levels";
// The same for a multisampled pair's sample count: GLSL 4.30 has no textureSamples without
// GL_ARB_shader_texture_image_samples, and Dawn's GL backend fills it from the same uniform buffer.
export const GL_SAMPLES_SUFFIX = "_samples";

export struct GPUShaderBinding {
	group: int32;
	binding: int32;
	kind: GPUShaderBindingKind | null;
	visibility: int32;
	size: int32;
	sampleType: GPUTextureSampleType | null;
	samplerType: GPUSamplerBindingType | null;
	bufferType: GPUBufferBindingType | null;
	viewDimension: GPUTextureViewDimension | null;
	multisampled: boolean;
	storageAccess: GPUStorageTextureAccess | null;
	storageFormat: GPUTextureFormat | null;
	nativeSlot: int32;
	nativeName: string | null;
	textureBinding: int32;
}

export struct GPUShaderAttribute {
	location: int32;
	nativeName: string | null;
	semanticIndex: int32;
	// The scalar the vertex stage reads at this location; null leaves the format unchecked, for a
	// descriptor written by hand around shader text that Void does not parse.
	baseType: GPUVertexBaseType | null;
}

export struct GPUShaderModuleDescriptor {
	label: string | null;
	vertexCode: string;
	vertexEntryPoint: string;
	fragmentCode: string;
	fragmentEntryPoint: string;
	computeCode: string;
	computeEntryPoint: string;
	// A stage's precompiled bytes in the backend's native format (DXBC on d3d11), used instead of
	// compiling that stage's code; empty is none. A backend that compiles text stops on a non-empty one.
	vertexBytecode: Vec<uint8>;
	fragmentBytecode: Vec<uint8>;
	computeBytecode: Vec<uint8>;
	// WGSL instance_index and MSL instance_id include firstInstance but HLSL and GLSL count from 0: a draw with
	// firstInstance != 0 on a vertex stage that reads it stops instead of differing per backend.
	readsInstanceIndex: boolean;
	// WGSL vertex_index, GLSL gl_VertexID and MSL vertex_id include firstVertex and baseVertex but HLSL SV_VertexID
	// does not: a draw with either != 0 on a vertex stage that reads it stops instead of differing per backend.
	readsVertexIndex: boolean;
	// Dawn's ShaderModuleCompilationOptions.strictMath: on Metal, safe math (NaN and infinity kept,
	// no reassociation) where the default is relaxed. Read where MSL compiles at load.
	strictMath: boolean;
	workgroupSize: int32[3];
	bindings: Vec<GPUShaderBinding>;
	attributes: GPUShaderAttribute[GPU_MAX_VERTEX_ATTRIBUTES];
}

export const UNLIMITED_UNIFORM_BYTES: int64 = 0x7FFFFFFF;

function visibilityRefusal(binding: GPUShaderBinding, compute: boolean): string {
	const render = (GPUShaderStage.VERTEX as int32) | (GPUShaderStage.FRAGMENT as int32);
	const allowed = compute ? GPUShaderStage.COMPUTE as int32 : render;
	if (binding.visibility == 0 || (binding.visibility & ~allowed) != 0) {
		return `shader binding ${binding.binding} has visibility ${binding.visibility}, but a ${compute ? "compute" : "vertex and fragment"} module allows only ${allowed}`;
	}
	return "";
}

function vertexWriteRefusal(binding: GPUShaderBinding): string {
	if ((binding.visibility & (GPUShaderStage.VERTEX as int32)) == 0) { return ""; }
	const kind = binding.kind;
	const bufferType: string = binding.bufferType ?? "";
	const access: string = binding.storageAccess ?? "";
	const writes = kind == "storage-buffer" && bufferType == "storage" ||
		kind == "storage-texture" && (access == "write-only" || access == "read-write");
	return writes ? `shader binding ${binding.binding} is writable storage in the vertex stage, which WebGPU does not allow` : "";
}

export function stageStorageRefusal(binding: int32, stage: string, blocks: int32, context: string): string {
	if (blocks > 0) { return ""; }
	return `shader binding ${binding} is a storage buffer read in the ${stage} stage, and ${context} has no shader storage blocks there`;
}

// A uint or sint texture cannot be filtered (WebGPU's bind group layout rule, sokol's
// VALIDATE_SHADERDESC_NONFILTERING_SAMPLER_REQUIRED), so a sampler paired with one must be non-filtering.
function integerTexturePairRefusal(bindings: Readonly<Span<GPUShaderBinding>>): string {
	for (let i = 0; i < bindings.length; i++) {
		const kind = bindings[i].kind;
		const samplerType = bindings[i].samplerType;
		if (kind != "sampler" || bindings[i].textureBinding < 0 || samplerType == "non-filtering") { continue; }
		for (let j = 0; j < bindings.length; j++) {
			const textureKind = bindings[j].kind;
			const sampleType: string = bindings[j].sampleType ?? "";
			if (textureKind == "texture" && bindings[j].binding == bindings[i].textureBinding && (sampleType == "uint" || sampleType == "sint")) {
				return `sampler binding ${bindings[i].binding} is '${samplerType ?? "filtering"}' but pairs with the ${sampleType} texture binding ${bindings[j].binding}; an integer texture needs a non-filtering sampler`;
			}
		}
	}
	return "";
}

function boundBefore(bindings: Readonly<Span<GPUShaderBinding>>, i: int32): boolean {
	for (let j = 0; j < i; j++) {
		if (bindings[j].kind == bindings[i].kind && bindings[j].binding == bindings[i].binding) { return true; }
	}
	return false;
}

function stageRefusal(bindings: Readonly<Span<GPUShaderBinding>>, stage: GPUShaderStage, stageName: string, limits: GPUSupportedLimits): string {
	let textures = 0;
	let samplers = 0;
	let storageBuffers = 0;
	let storageTextures = 0;
	for (let i = 0; i < bindings.length; i++) {
		const kind = bindings[i].kind;
		if (kind == null || (bindings[i].visibility & (stage as int32)) == 0) { continue; }
		if (bindings[i].binding == DUMMY_SAMPLER_BINDING || boundBefore(bindings, i)) { continue; }
		if (kind == "texture") { textures += 1; }
		if (kind == "sampler") { samplers += 1; }
		if (kind == "storage-buffer") { storageBuffers += 1; }
		if (kind == "storage-texture") { storageTextures += 1; }
	}
	const storageBufferLimit = stage == GPUShaderStage.VERTEX ? limits.maxStorageBuffersInVertexStage : limits.maxStorageBuffersPerShaderStage;
	const storageBufferName = stage == GPUShaderStage.VERTEX ? "maxStorageBuffersInVertexStage" : "maxStorageBuffersPerShaderStage";
	if (textures > limits.maxSampledTexturesPerShaderStage) {
		return `the ${stageName} stage binds ${textures} sampled textures, over maxSampledTexturesPerShaderStage ${limits.maxSampledTexturesPerShaderStage}`;
	}
	if (samplers > limits.maxSamplersPerShaderStage) {
		return `the ${stageName} stage binds ${samplers} samplers, over maxSamplersPerShaderStage ${limits.maxSamplersPerShaderStage}`;
	}
	if (storageBuffers > storageBufferLimit) {
		return `the ${stageName} stage binds ${storageBuffers} storage buffers, over ${storageBufferName} ${storageBufferLimit}`;
	}
	if (storageTextures > limits.maxStorageTexturesPerShaderStage) {
		return `the ${stageName} stage binds ${storageTextures} storage textures, over maxStorageTexturesPerShaderStage ${limits.maxStorageTexturesPerShaderStage}`;
	}
	return "";
}

export function shaderStageRefusal(bindings: Readonly<Span<GPUShaderBinding>>, compute: boolean, limits: GPUSupportedLimits): string {
	const stages: GPUShaderStage[] = compute ? [GPUShaderStage.COMPUTE] : [GPUShaderStage.VERTEX, GPUShaderStage.FRAGMENT];
	for (const stage of stages) {
		const stageName = stage == GPUShaderStage.COMPUTE ? "compute" : stage == GPUShaderStage.VERTEX ? "vertex" : "fragment";
		const refusal = stageRefusal(bindings, stage, stageName, limits);
		if (refusal != "") { return refusal; }
	}
	return "";
}

export function shaderBindingsRefusal(bindings: Readonly<Span<GPUShaderBinding>>, compute: boolean, maxUniformBytes: int64): string {
	let uniforms = 0;
	let resources = 0;
	for (let i = 0; i < bindings.length; i++) {
		const kind = bindings[i].kind;
		if (kind == null) { continue; }
		const visibility = visibilityRefusal(bindings[i], compute);
		if (visibility != "") { return visibility; }
		const vertexWrite = vertexWriteRefusal(bindings[i]);
		if (vertexWrite != "") { return vertexWrite; }
		const binding = bindings[i].binding;
		const group = bindings[i].group;
		const expected = kind == "uniform" ? GPU_UNIFORM_GROUP : GPU_RESOURCE_GROUP;
		if (group != expected) { return `shader binding ${binding} (${kind}) belongs in group ${expected}, not ${group}`; }
		if (kind == "uniform") {
			const size = bindings[i].size;
			if (size <= 0) { return `uniform binding ${binding} needs its block size`; }
			if ((size as int64) > maxUniformBytes) {
				return `uniform binding ${binding} of ${size} bytes is over the limit of ${maxUniformBytes}`;
			}
			uniforms += 1;
			if (uniforms > GPU_MAX_UNIFORM_BLOCKS) { return `a shader module has over ${GPU_MAX_UNIFORM_BLOCKS} uniform blocks`; }
		} else if (binding != DUMMY_SAMPLER_BINDING && !boundBefore(bindings, i)) {
			resources += 1;
			if (resources > GPU_MAX_BIND_GROUP_ENTRIES) { return `a shader module has over ${GPU_MAX_BIND_GROUP_ENTRIES} resources, the entries one bind group holds`; }
		}
	}
	return integerTexturePairRefusal(bindings);
}

export struct GPUVertexAttribute {
	format: GPUVertexFormat | null;
	offset: int32;
	shaderLocation: int32;
}

export struct GPUVertexBufferLayout {
	arrayStride: int32;
	stepMode: GPUVertexStepMode | null;
	attributes: GPUVertexAttribute[GPU_MAX_VERTEX_ATTRIBUTES];
}

export struct GPUVertexState {
	module: GPUShaderModule;
	buffers: GPUVertexBufferLayout[GPU_MAX_VERTEX_BUFFERS];
}

export struct GPUBlendComponent {
	operation: GPUBlendOperation | null;
	srcFactor: GPUBlendFactor | null;
	dstFactor: GPUBlendFactor | null;
}

export struct GPUBlendState {
	color: GPUBlendComponent;
	alpha: GPUBlendComponent;
}

// `blend` absent is WebGPU's "no blending"; Void marks it with `blendEnabled`, since a
// nullable struct field is a heap carrier.
export struct GPUColorTargetState {
	format: GPUTextureFormat | null;
	blendEnabled: boolean;
	blend: GPUBlendState;
	writeMask: int32 | null;
}

export struct GPUFragmentState {
	module: GPUShaderModule;
	targets: GPUColorTargetState[GPU_MAX_COLOR_ATTACHMENTS];
}

export struct GPUPrimitiveState {
	topology: GPUPrimitiveTopology | null;
	stripIndexFormat: GPUIndexFormat | null;
	frontFace: GPUFrontFace | null;
	cullMode: GPUCullMode | null;
	unclippedDepth: boolean;
	polygonMode: GPUPolygonMode | null;
}

export struct GPUStencilFaceState {
	compare: GPUCompareFunction | null;
	failOp: GPUStencilOperation | null;
	depthFailOp: GPUStencilOperation | null;
	passOp: GPUStencilOperation | null;
}

export struct GPUDepthStencilState {
	format: GPUTextureFormat | null;
	depthWriteEnabled: boolean;
	depthCompare: GPUCompareFunction | null;
	stencilFront: GPUStencilFaceState;
	stencilBack: GPUStencilFaceState;
	stencilReadMask: uint32 | null;
	stencilWriteMask: uint32 | null;
	depthBias: int32;
	depthBiasSlopeScale: float32;
	depthBiasClamp: float32;
}

export struct GPUMultisampleState { count: int32; }

// `depthStencil.format` "" means no depth attachment; `fragment.targets` with no format means
// a depth-only pipeline.
export struct GPURenderPipelineDescriptor {
	label: string | null;
	vertex: GPUVertexState;
	primitive: GPUPrimitiveState;
	depthStencil: GPUDepthStencilState;
	multisample: GPUMultisampleState;
	fragment: GPUFragmentState;
}

export struct GPUProgrammableStage {
	module: GPUShaderModule;
	entryPoint: string;
}

export struct GPUComputePipelineDescriptor {
	label: string | null;
	compute: GPUProgrammableStage;
}

export const GPU_NO_QUERY_INDEX = -1;

// `querySet` 0 means no timestamps; an index of GPU_NO_QUERY_INDEX skips that end of the pass.
export struct GPUPassTimestampWrites {
	querySet: GPUQuerySet;
	beginningOfPassWriteIndex: int32;
	endOfPassWriteIndex: int32;
}

export struct GPUComputePassDescriptor {
	label: string | null;
	timestampWrites: GPUPassTimestampWrites;
}

export struct GPUQuerySetDescriptor {
	label: string | null;
	type: GPUQueryType | null;
	count: int32;
}

export struct GPUSupportedLimits {
	maxTextureDimension1D: int32;
	maxTextureDimension2D: int32;
	maxTextureDimension3D: int32;
	maxTextureArrayLayers: int32;
	maxBindGroups: int32;
	maxSampledTexturesPerShaderStage: int32;
	maxSamplersPerShaderStage: int32;
	maxStorageBuffersPerShaderStage: int32;
	maxStorageBuffersInVertexStage: int32;
	maxStorageTexturesPerShaderStage: int32;
	maxUniformBuffersPerShaderStage: int32;
	maxUniformBufferBindingSize: int64;
	maxStorageBufferBindingSize: int64;
	maxVertexBuffers: int32;
	maxVertexAttributes: int32;
	maxColorAttachments: int32;
	maxComputeWorkgroupSizeX: int32;
	maxComputeWorkgroupSizeY: int32;
	maxComputeWorkgroupSizeZ: int32;
	maxComputeInvocationsPerWorkgroup: int32;
	maxComputeWorkgroupsPerDimension: int32;
	minUniformBufferOffsetAlignment: int32;
	minStorageBufferOffsetAlignment: int32;
}

export struct GPUSupportedFeatures { bits: uint32; }

export function featureBit(name: GPUFeatureName): uint32 {
	return match (name) {
		"timestamp-query" => 0x1,
		"texture-compression-bc" => 0x2,
		"texture-compression-etc2" => 0x4,
		"texture-compression-astc" => 0x8,
		"depth32float-stencil8" => 0x10,
		"depth-clip-control" => 0x20,
		"float32-filterable" => 0x40,
		"float32-blendable" => 0x80,
		"rg11b10ufloat-renderable" => 0x100,
		"bgra8unorm-storage" => 0x200,
		"indirect-first-instance" => 0x400,
		"shader-f16" => 0x800,
		"dual-source-blending" => 0x1000,
		"polygon-mode-line" => 0x2000,
	};
}

export enum BindingKind {
	Uniform,
	Texture,
	Sampler,
	StorageBuffer,
	StorageTexture,
}

@noinline function stopOnMember(backend: string, member: string, value: string): int32 {
	console.log(`webgpu ${backend}: ${member} '${value}' is not supported`);
	unreachable;
}

export function bindingKind(kind: string, backend: string): BindingKind {
	return match (kind) {
		"uniform" => BindingKind.Uniform,
		"texture" => BindingKind.Texture,
		"sampler" => BindingKind.Sampler,
		"storage-buffer" => BindingKind.StorageBuffer,
		"storage-texture" => BindingKind.StorageTexture,
		_ => stopOnMember(backend, "GPUShaderBinding.kind", kind) as BindingKind,
	};
}

export function linearFilter(filter: string, member: string, backend: string): boolean {
	const value = match (filter) {
		"" | "nearest" => 0,
		"linear" => 1,
		_ => stopOnMember(backend, member, filter),
	};
	return value == 1;
}

// Dawn's TexelBlockInfo: `blockBytes` per block of `blockSide` x `blockSide` texels, 1 for a format
// that is not compressed.
export struct TextureFormatFacts {
	index: int32;
	blockBytes: int32;
	blockSide: int32;
	depth: boolean;
	stencil: boolean;
}

export const FORMAT_COUNT = 32;

function colorFacts(index: int32, blockBytes: int32): TextureFormatFacts {
	return { index: index, blockBytes: blockBytes, blockSide: 1, depth: false, stencil: false };
}

function compressedFacts(index: int32, blockBytes: int32): TextureFormatFacts {
	return { index: index, blockBytes: blockBytes, blockSide: 4, depth: false, stencil: false };
}

// The feature a compressed format needs, or null for a format that is not compressed.
export function compressionFeature(format: string): GPUFeatureName | null {
	if (format.startsWith("bc")) { return "texture-compression-bc"; }
	if (format.startsWith("etc2") || format.startsWith("eac")) { return "texture-compression-etc2"; }
	return format.startsWith("astc") ? "texture-compression-astc" : null;
}

export function isCompressedFormat(format: string): boolean { return compressionFeature(format) != null; }

@noinline export function stopOnFormat(backend: string, member: string, value: string): TextureFormatFacts {
	console.log(`webgpu ${backend}: ${member} '${value}' is not supported`);
	unreachable;
}

export function textureFormatFacts(format: string, member: string, backend: string): TextureFormatFacts {
	return match (format) {
		"r8unorm" => colorFacts(0, 1),
		"rg8unorm" => colorFacts(1, 2),
		"rgba8unorm" => colorFacts(2, 4),
		"rgba8unorm-srgb" => colorFacts(3, 4),
		"bgra8unorm" => colorFacts(4, 4),
		"bgra8unorm-srgb" => colorFacts(5, 4),
		"rgba8uint" => colorFacts(6, 4),
		"rgba8sint" => colorFacts(7, 4),
		"r16float" => colorFacts(8, 2),
		"rg16float" => colorFacts(9, 4),
		"rgba16float" => colorFacts(10, 8),
		"rgba16uint" => colorFacts(11, 8),
		"r32float" => colorFacts(12, 4),
		"rg32float" => colorFacts(13, 8),
		"rgba32float" => colorFacts(14, 16),
		"rgba32uint" => colorFacts(15, 16),
		"r32uint" => colorFacts(16, 4),
		"rgb10a2unorm" => colorFacts(17, 4),
		"rg11b10ufloat" => colorFacts(18, 4),
		"depth16unorm" => ({ index: 19, blockBytes: 2, blockSide: 1, depth: true, stencil: false }),
		"depth32float" => ({ index: 20, blockBytes: 4, blockSide: 1, depth: true, stencil: false }),
		"depth24plus-stencil8" => ({ index: 21, blockBytes: 8, blockSide: 1, depth: true, stencil: true }),
		"bc1-rgba-unorm" => compressedFacts(22, 8),
		"bc3-rgba-unorm" => compressedFacts(23, 16),
		"bc4-r-unorm" => compressedFacts(24, 8),
		"bc5-rg-unorm" => compressedFacts(25, 16),
		"bc7-rgba-unorm" => compressedFacts(26, 16),
		"etc2-rgb8unorm" => compressedFacts(27, 8),
		"etc2-rgba8unorm" => compressedFacts(28, 16),
		"eac-r11unorm" => compressedFacts(29, 8),
		"eac-rg11unorm" => compressedFacts(30, 16),
		"astc-4x4-unorm" => compressedFacts(31, 16),
		_ => stopOnFormat(backend, member, format),
	};
}

export function nativeAt<T>(table: T[], members: int32, index: int32, backend: string, what: string): T {
	if (table.length != members) { stop(`webgpu ${backend}: the ${what} table has ${table.length} entries for ${members} members`); }
	return table[index];
}

export function compareIndex(value: string | null, member: string, backend: string): int32 {
	const name = value ?? "";
	return match (name) {
		"never" => 0,
		"less" => 1,
		"equal" => 2,
		"less-equal" => 3,
		"greater" => 4,
		"not-equal" => 5,
		"greater-equal" => 6,
		"" | "always" => 7,
		_ => stopOnMember(backend, member, name),
	};
}

export function compareNative<T>(table: T[], value: string | null, member: string, backend: string): T {
	return nativeAt(table, 8, compareIndex(value, member, backend), backend, "compare function");
}

export function blendFactorIndex(value: string | null, member: string, backend: string): int32 {
	const factor = value ?? "one";
	return match (factor) {
		"zero" => 0,
		"one" => 1,
		"src" => 2,
		"one-minus-src" => 3,
		"src-alpha" => 4,
		"one-minus-src-alpha" => 5,
		"dst" => 6,
		"one-minus-dst" => 7,
		"dst-alpha" => 8,
		"one-minus-dst-alpha" => 9,
		"src-alpha-saturated" => 10,
		"constant" => 11,
		"one-minus-constant" => 12,
		_ => stopOnMember(backend, member, factor),
	};
}

export function blendFactorNative<T>(table: T[], value: string | null, member: string, backend: string): T {
	return nativeAt(table, 13, blendFactorIndex(value, member, backend), backend, "blend factor");
}

export function blendOperationIndex(value: string, member: string, backend: string): int32 {
	return match (value) {
		"" | "add" => 0,
		"subtract" => 1,
		"reverse-subtract" => 2,
		"min" => 3,
		"max" => 4,
		_ => stopOnMember(backend, member, value),
	};
}

export function blendOperationNative<T>(table: T[], value: string, member: string, backend: string): T {
	return nativeAt(table, 5, blendOperationIndex(value, member, backend), backend, "blend operation");
}

export function stencilOperationIndex(value: string, member: string, backend: string): int32 {
	return match (value) {
		"" | "keep" => 0,
		"zero" => 1,
		"replace" => 2,
		"invert" => 3,
		"increment-clamp" => 4,
		"decrement-clamp" => 5,
		"increment-wrap" => 6,
		"decrement-wrap" => 7,
		_ => stopOnMember(backend, member, value),
	};
}

export function stencilOperationNative<T>(table: T[], value: string, member: string, backend: string): T {
	return nativeAt(table, 8, stencilOperationIndex(value, member, backend), backend, "stencil operation");
}

export function vertexFormatIndex(value: string, member: string, backend: string): int32 {
	return match (value) {
		"uint8x2" => 0,
		"uint8x4" => 1,
		"sint8x2" => 2,
		"sint8x4" => 3,
		"unorm8x2" => 4,
		"unorm8x4" => 5,
		"snorm8x2" => 6,
		"snorm8x4" => 7,
		"uint16x2" => 8,
		"uint16x4" => 9,
		"sint16x2" => 10,
		"sint16x4" => 11,
		"unorm16x2" => 12,
		"unorm16x4" => 13,
		"snorm16x2" => 14,
		"snorm16x4" => 15,
		"float16x2" => 16,
		"float16x4" => 17,
		"float32" => 18,
		"float32x2" => 19,
		"float32x3" => 20,
		"float32x4" => 21,
		"uint32" => 22,
		"uint32x2" => 23,
		"uint32x3" => 24,
		"uint32x4" => 25,
		"sint32" => 26,
		"sint32x2" => 27,
		"sint32x3" => 28,
		"sint32x4" => 29,
		_ => stopOnMember(backend, member, value),
	};
}

export function vertexFormatNative<T>(table: T[], value: string, member: string, backend: string): T {
	return nativeAt(table, 30, vertexFormatIndex(value, member, backend), backend, "vertex format");
}

export function addressModeIndex(value: string, member: string, backend: string): int32 {
	return match (value) {
		"" | "clamp-to-edge" => 0,
		"repeat" => 1,
		"mirror-repeat" => 2,
		_ => stopOnMember(backend, member, value),
	};
}

export function addressModeNative<T>(table: T[], value: string, member: string, backend: string): T {
	return nativeAt(table, 3, addressModeIndex(value, member, backend), backend, "address mode");
}

export function topologyIndex(value: string | null, member: string, backend: string): int32 {
	const name = value ?? "";
	return match (name) {
		"point-list" => 0,
		"line-list" => 1,
		"line-strip" => 2,
		"" | "triangle-list" => 3,
		"triangle-strip" => 4,
		_ => stopOnMember(backend, member, name),
	};
}

export function topologyNative<T>(table: T[], value: string | null, member: string, backend: string): T {
	return nativeAt(table, 5, topologyIndex(value, member, backend), backend, "primitive topology");
}

export struct GPUBindGroupEntry {
	binding: int32;
	buffer: GPUBuffer;
	offset: int64;
	size: int64;
	textureView: GPUTextureView;
	sampler: GPUSampler;
}

export struct GPUBindGroupDescriptor {
	label: string | null;
	layout: GPUBindGroupLayout;
	entries: GPUBindGroupEntry[GPU_MAX_BIND_GROUP_ENTRIES];
}

export struct GPURenderPassColorAttachment {
	view: GPUTextureView;
	resolveTarget: GPUTextureView;
	clearValue: GPUColor;
	loadOp: GPULoadOp | null;
	storeOp: GPUStoreOp | null;
	depthSlice: int32;
}

export struct GPURenderPassDepthStencilAttachment {
	view: GPUTextureView;
	depthClearValue: float32;
	depthLoadOp: GPULoadOp | null;
	depthStoreOp: GPUStoreOp | null;
	stencilClearValue: uint32;
	stencilLoadOp: GPULoadOp | null;
	stencilStoreOp: GPUStoreOp | null;
}

export struct GPURenderPassDescriptor {
	label: string | null;
	colorAttachments: GPURenderPassColorAttachment[GPU_MAX_COLOR_ATTACHMENTS];
	depthStencilAttachment: GPURenderPassDepthStencilAttachment;
	timestampWrites: GPUPassTimestampWrites;
	occlusionQuerySet: GPUQuerySet;
}

export struct GPUOrigin3D { x: int32; y: int32; z: int32; }
export struct GPUTexelCopyTextureInfo { texture: GPUTexture; mipLevel: int32; origin: GPUOrigin3D; }
export struct GPUTexelCopyBufferLayout { offset: int64; bytesPerRow: int32; rowsPerImage: int32; }
export struct GPUTexelCopyBufferInfo { buffer: GPUBuffer; offset: int64; bytesPerRow: int32; rowsPerImage: int32; }

@noinline export function stop(message: string): never {
	console.log(`webgpu: ${message}`);
	unreachable;
}

export function labelText(label: string | null): string {
	if (label === null) { return ""; }
	return label;
}

export function labelOf(label: string | null): string {
	if (label === null) { return "an unlabeled resource"; }
	return `'${label}'`;
}

@noinline function stopOnUnported(backend: string, what: string): void {
	console.log(`webgpu ${backend}: ${what} is not ported to ${backend} yet`);
	unreachable;
}

export function firstInstanceRefusal(call: string, pipeline: string, firstInstance: int32): string {
	return `${call} with firstInstance ${firstInstance} on pipeline ${pipeline}: firstInstance must be 0 because the vertex stage reads instance_index`;
}

export function vertexOffsetRefusal(call: string, pipeline: string, member: string, offset: int32): string {
	return `${call} with ${member} ${offset} on pipeline ${pipeline}: ${member} must be 0 because the vertex stage reads vertex_index`;
}

// A backend that has not ported a descriptor member calls the helper for its descriptor: a member
// at WebGPU's default passes, any other value stops naming the member, the value and the backend.
// PENDING3D: pcf5-comparison-sampler
@noinline export function stopOnUnportedShaderBindings(backend: string, descriptor: GPUShaderModuleDescriptor): void {
	for (const b of descriptor.bindings) {
		const sampleType: string = b.sampleType ?? "";
		if (sampleType != "" && sampleType != "float" && sampleType != "unfilterable-float" && sampleType != "uint" && sampleType != "sint") {
			stopOnUnported(backend, `GPUShaderBinding.sampleType '${sampleType}'`);
		}
		const samplerType = b.samplerType;
		if (samplerType == "comparison") { stopOnUnported(backend, `GPUShaderBinding.samplerType 'comparison'`); }
	}
	stopOnUnportedMultisampledBindings(backend, descriptor);
}

// A backend that samples depth bindings and comparison samplers, as GL does through its
// sampler objects' compare mode, refuses only a multisampled binding.
@noinline export function stopOnUnportedMultisampledBindings(backend: string, descriptor: GPUShaderModuleDescriptor): void {
	for (const b of descriptor.bindings) {
		if (b.multisampled) { stopOnUnported(backend, `GPUShaderBinding.multisampled`); }
	}
}

@noinline export function stopOnUnportedShaderBytecode(backend: string, descriptor: GPUShaderModuleDescriptor): void {
	if (descriptor.vertexBytecode.length > 0) { stopOnUnported(backend, `GPUShaderModuleDescriptor.vertexBytecode`); }
	if (descriptor.fragmentBytecode.length > 0) { stopOnUnported(backend, `GPUShaderModuleDescriptor.fragmentBytecode`); }
	if (descriptor.computeBytecode.length > 0) { stopOnUnported(backend, `GPUShaderModuleDescriptor.computeBytecode`); }
}

export function alignedToBlock(texels: int32, blockSide: int32): int32 {
	return (texels + blockSide - 1) / blockSide * blockSide;
}

// WebGPU copies whole blocks, so a copy of a compressed mip smaller than a block names the block's
// size; Metal, Vulkan and GL take the mip's own size there (Dawn ClampToMipLevelVirtualSize).
export function sizeInsideMip(size: GPUExtent3D, width: int32, height: int32, destination: GPUTexelCopyTextureInfo): GPUExtent3D {
	const mipWidth = Math.max(1, width >> destination.mipLevel);
	const mipHeight = Math.max(1, height >> destination.mipLevel);
	return {
		width: Math.min(size.width, mipWidth - destination.origin.x),
		height: Math.min(size.height, mipHeight - destination.origin.y),
		depthOrArrayLayers: size.depthOrArrayLayers,
	};
}

// `width` and `height` are the texture's mip 0; the validator derives the destination mip's size.
// For a compressed format a row, bytesPerRow and rowsPerImage count rows of blocks, as WebGPU's do.
@noinline export function checkedTexelWritePitch(
	width: int32,
	height: int32,
	mipLevelCount: int32,
	arrayLayers: int32,
	blockBytes: int32,
	blockSide: int32,
	dataBytes: int64,
	destination: GPUTexelCopyTextureInfo,
	layout: GPUTexelCopyBufferLayout,
	size: GPUExtent3D,
): int32 {
	const id = destination.texture.id;
	const origin = destination.origin;
	const mip = destination.mipLevel;
	if (mip < 0 || mip >= mipLevelCount) { stop(`writeTexture destination.mipLevel ${mip} of GPUTexture ${id}, which has ${mipLevelCount} mips`); }
	const mipWidth = alignedToBlock(Math.max(1, width >> mip), blockSide);
	const mipHeight = alignedToBlock(Math.max(1, height >> mip), blockSide);
	if (origin.z < 0 || size.depthOrArrayLayers <= 0 || origin.z + size.depthOrArrayLayers > arrayLayers) {
		stop(`writeTexture origin.z ${origin.z} / size.depthOrArrayLayers ${size.depthOrArrayLayers} overruns GPUTexture ${id}, which has ${arrayLayers} layers`);
	}
	if (size.width <= 0 || size.height <= 0) { stop(`writeTexture size ${size.width}x${size.height} needs a positive width and height`); }
	if (origin.x < 0 || origin.y < 0 || origin.x + size.width > mipWidth || origin.y + size.height > mipHeight) {
		stop(`writeTexture of ${size.width}x${size.height} at origin ${origin.x},${origin.y} overruns mip ${mip} of GPUTexture ${id}, ${mipWidth}x${mipHeight}`);
	}
	if (origin.x % blockSide != 0 || origin.y % blockSide != 0 || size.width % blockSide != 0 || size.height % blockSide != 0) {
		stop(`writeTexture of ${size.width}x${size.height} at origin ${origin.x},${origin.y} on GPUTexture ${id} is not whole ${blockSide}x${blockSide} blocks`);
	}
	const rowBytes = size.width / blockSide * blockBytes;
	const rows = size.height / blockSide;
	const bytesPerRow = layout.bytesPerRow == 0 ? rowBytes : layout.bytesPerRow;
	if (bytesPerRow < rowBytes) { stop(`writeTexture bytesPerRow ${bytesPerRow} is below a row of ${rowBytes}`); }
	if (bytesPerRow % blockBytes != 0) {
		stop(`writeTexture bytesPerRow ${bytesPerRow} is not a whole number of ${blockBytes}-byte ${blockSide == 1 ? "texels" : "blocks"}`);
	}
	if (size.depthOrArrayLayers > 1 && layout.rowsPerImage < rows) {
		stop(`writeTexture rowsPerImage ${layout.rowsPerImage} is below the copy height ${rows} of ${size.depthOrArrayLayers} images`);
	}
	const imageBytes = (bytesPerRow as int64) * (layout.rowsPerImage as int64);
	const needed = layout.offset + imageBytes * ((size.depthOrArrayLayers - 1) as int64)
		+ (bytesPerRow as int64) * ((rows - 1) as int64) + (rowBytes as int64);
	if (layout.offset < 0 || needed > dataBytes) {
		stop(`writeTexture needs ${needed} bytes of data and was given ${dataBytes}`);
	}
	return bytesPerRow;
}

export struct GPUExternalImage { id: int32; }

export function bufferCopyRefusal(
	sourceId: uint32,
	sourceSize: int64,
	sourceOffset: int64,
	destinationId: uint32,
	destinationSize: int64,
	destinationOffset: int64,
	size: int64,
): string {
	if (size < 0 || size % 4 != 0) { return `copyBufferToBuffer size ${size} is not a non-negative multiple of 4`; }
	if (sourceOffset < 0 || sourceOffset % 4 != 0) { return `copyBufferToBuffer sourceOffset ${sourceOffset} is not a non-negative multiple of 4`; }
	if (destinationOffset < 0 || destinationOffset % 4 != 0) {
		return `copyBufferToBuffer destinationOffset ${destinationOffset} is not a non-negative multiple of 4`;
	}
	if (sourceOffset + size > sourceSize) {
		return `copyBufferToBuffer of ${size} bytes at sourceOffset ${sourceOffset} overruns GPUBuffer ${sourceId} of ${sourceSize}`;
	}
	if (destinationOffset + size > destinationSize) {
		return `copyBufferToBuffer of ${size} bytes at destinationOffset ${destinationOffset} overruns GPUBuffer ${destinationId} of ${destinationSize}`;
	}
	if (sourceId == destinationId && sourceOffset < destinationOffset + size && destinationOffset < sourceOffset + size) {
		return `copyBufferToBuffer ranges overlap inside GPUBuffer ${sourceId}`;
	}
	return "";
}

@noinline export function checkedBufferCopy(
	sourceId: uint32,
	sourceSize: int64,
	sourceOffset: int64,
	destinationId: uint32,
	destinationSize: int64,
	destinationOffset: int64,
	size: int64,
): void {
	refuse(bufferCopyRefusal(sourceId, sourceSize, sourceOffset, destinationId, destinationSize, destinationOffset, size));
}

// A size of 0 means the rest of the buffer, as WebGPU's omitted size does.
@noinline export function checkedMapRange(member: string, id: uint32, bufferSize: int64, offset: int64, size: int64): int64 {
	if (offset < 0 || offset % 8 != 0) { stop(`${member} offset ${offset} of GPUBuffer ${id} is not a non-negative multiple of 8`); }
	const length = size == 0 ? bufferSize - offset : size;
	if (length <= 0 || length % 4 != 0) { stop(`${member} size ${length} of GPUBuffer ${id} is not a positive multiple of 4`); }
	if (offset + length > bufferSize) { stop(`${member} of ${length} bytes at ${offset} overruns GPUBuffer ${id} of ${bufferSize}`); }
	return length;
}

// `width`/`height` are mip 0; `arrayLayers` is the layer count of a 2d texture and the depth of a 3d one.
@noinline export function checkedTexelCopyRegion(
	member: string,
	id: uint32,
	width: int32,
	height: int32,
	mipLevelCount: int32,
	arrayLayers: int32,
	volume: boolean,
	info: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
): void {
	const origin = info.origin;
	const mip = info.mipLevel;
	if (mip < 0 || mip >= mipLevelCount) { stop(`${member}.mipLevel ${mip} of GPUTexture ${id}, which has ${mipLevelCount} mips`); }
	const mipWidth = Math.max(1, width >> mip);
	const mipHeight = Math.max(1, height >> mip);
	const depth = volume ? Math.max(1, arrayLayers >> mip) : arrayLayers;
	if (origin.z < 0 || size.depthOrArrayLayers <= 0 || origin.z + size.depthOrArrayLayers > depth) {
		stop(`${member} origin.z ${origin.z} / size.depthOrArrayLayers ${size.depthOrArrayLayers} overruns GPUTexture ${id}, which has ${depth} layers at mip ${mip}`);
	}
	if (size.width <= 0 || size.height <= 0) { stop(`${member} size ${size.width}x${size.height} needs a positive width and height`); }
	if (origin.x < 0 || origin.y < 0 || origin.x + size.width > mipWidth || origin.y + size.height > mipHeight) {
		stop(`${member} of ${size.width}x${size.height} at origin ${origin.x},${origin.y} overruns mip ${mip} of GPUTexture ${id}, ${mipWidth}x${mipHeight}`);
	}
}

// WebGPU copies a depth aspect only whole and only for depth16unorm (both ways) and depth32float
// (out); a combined depth-stencil format needs an aspect, which GPUTexelCopyTextureInfo does not carry.
@noinline export function checkedDepthTexelCopy(
	member: string,
	id: uint32,
	format: GPUTextureFormat,
	stencil: boolean,
	writes: boolean,
	width: int32,
	height: int32,
	mipLevel: int32,
	size: GPUExtent3D,
): void {
	const name: string = format;
	if (stencil) { stop(`${member}: ${name} GPUTexture ${id} has no single copyable aspect, and GPUTexelCopyTextureInfo names none`); }
	if (writes && name == "depth32float") { stop(`${member}: depth32float GPUTexture ${id} is not a valid copy destination in WebGPU`); }
	if (size.width != Math.max(1, width >> mipLevel) || size.height != Math.max(1, height >> mipLevel)) {
		stop(`${member}: a depth GPUTexture ${id} is copied as a whole subresource in WebGPU`);
	}
}

// The buffer side of a texture<->buffer copy; returns the effective bytesPerRow.
@noinline export function checkedTexelBufferLayout(
	member: string,
	blockBytes: int32,
	bufferSize: int64,
	info: GPUTexelCopyBufferInfo,
	size: GPUExtent3D,
): int32 {
	const id = info.buffer.id;
	const rowBytes = size.width * blockBytes;
	if (info.bytesPerRow != 0 && info.bytesPerRow % 256 != 0) {
		stop(`${member}.bytesPerRow ${info.bytesPerRow} is not a multiple of 256`);
	}
	if ((size.height > 1 || size.depthOrArrayLayers > 1) && info.bytesPerRow == 0) {
		stop(`${member}.bytesPerRow is required when the copy spans more than one row`);
	}
	const bytesPerRow = info.bytesPerRow == 0 ? rowBytes : info.bytesPerRow;
	if (bytesPerRow < rowBytes) { stop(`${member}.bytesPerRow ${bytesPerRow} is below a row of ${rowBytes}`); }
	if (info.offset < 0 || info.offset % blockBytes != 0) {
		stop(`${member}.offset ${info.offset} is not a non-negative multiple of the ${blockBytes}-byte texel`);
	}
	if (info.rowsPerImage != 0 && info.rowsPerImage < size.height) {
		stop(`${member}.rowsPerImage ${info.rowsPerImage} is below the copy height ${size.height}`);
	}
	if (size.depthOrArrayLayers > 1 && info.rowsPerImage == 0) {
		stop(`${member}.rowsPerImage is required when the copy spans more than one image`);
	}
	const rowsPerImage = info.rowsPerImage == 0 ? size.height : info.rowsPerImage;
	const needed = info.offset + (bytesPerRow as int64) * (rowsPerImage as int64) * ((size.depthOrArrayLayers - 1) as int64)
		+ (bytesPerRow as int64) * ((size.height - 1) as int64) + (rowBytes as int64);
	if (needed > bufferSize) { stop(`${member} needs ${needed} bytes and GPUBuffer ${id} has ${bufferSize}`); }
	return bytesPerRow;
}

// `from*` describe the source texture at mip 0; the regions are already bounds-checked by checkedTexelCopyRegion.
@noinline export function checkedTextureToTextureCopy(
	source: GPUTexelCopyTextureInfo,
	destination: GPUTexelCopyTextureInfo,
	size: GPUExtent3D,
	fromFormat: GPUTextureFormat,
	toFormat: GPUTextureFormat,
	fromVolume: boolean,
	toVolume: boolean,
	fromDepth: boolean,
	fromWidth: int32,
	fromHeight: int32,
): void {
	const fromName: string = fromFormat;
	const toName: string = toFormat;
	if (fromName != toName) { stop(`copyTextureToTexture between formats '${fromName}' and '${toName}'`); }
	if (fromVolume != toVolume) { stop("copyTextureToTexture between a 3d and a 2d GPUTexture"); }
	const mipWidth = Math.max(1, fromWidth >> source.mipLevel);
	const mipHeight = Math.max(1, fromHeight >> source.mipLevel);
	if (fromDepth && (size.width != mipWidth || size.height != mipHeight)) {
		stop(`copyTextureToTexture of depth GPUTexture ${source.texture.id} copies a whole subresource in WebGPU`);
	}
	if (
		source.texture.id == destination.texture.id && source.mipLevel == destination.mipLevel
			&& source.origin.z < destination.origin.z + size.depthOrArrayLayers && destination.origin.z < source.origin.z + size.depthOrArrayLayers
			&& source.origin.x < destination.origin.x + size.width && destination.origin.x < source.origin.x + size.width
			&& source.origin.y < destination.origin.y + size.height && destination.origin.y < source.origin.y + size.height
	) {
		stop(`copyTextureToTexture regions overlap inside mip ${source.mipLevel} of GPUTexture ${source.texture.id}`);
	}
}

// `mapMode` is the buffer's current map (0 when unmapped); returns the byte length mapped.
@noinline export function checkedMapAsync(id: uint32, usage: int32, mapMode: int32, bufferSize: int64, mode: int32, offset: int64, size: int64): int64 {
	const read = mode == (GPUMapMode.READ as int32);
	if (!read && mode != (GPUMapMode.WRITE as int32)) { stop(`mapAsync mode ${mode} is not GPUMapMode READ or WRITE`); }
	const need = read ? GPUBufferUsage.MAP_READ as int32 : GPUBufferUsage.MAP_WRITE as int32;
	if ((usage & need) == 0) { stop(`mapAsync ${read ? "READ" : "WRITE"} on GPUBuffer ${id}, created without ${read ? "MAP_READ" : "MAP_WRITE"}`); }
	if (mapMode != 0) { stop(`mapAsync on GPUBuffer ${id}, which is already mapped`); }
	return checkedMapRange("mapAsync", id, bufferSize, offset, size);
}

// A size of 0 means the rest of the mapped range; returns the byte length.
@noinline export function checkedMappedRange(
	member: string,
	id: uint32,
	bufferSize: int64,
	currentMode: int32,
	mapOffset: int64,
	mapSize: int64,
	mode: int32,
	offset: int64,
	size: int64,
): int64 {
	if (currentMode != mode) { stop(`${member} on GPUBuffer ${id}, which is not mapped for ${mode == 1 ? "READ" : "WRITE"}`); }
	const length = checkedMapRange(member, id, bufferSize, offset, size == 0 ? mapOffset + mapSize - offset : size);
	if (offset < mapOffset || offset + length > mapOffset + mapSize) {
		stop(`${member} of ${length} bytes at ${offset} leaves the mapped range ${mapOffset}..${mapOffset + mapSize} of GPUBuffer ${id}`);
	}
	return length;
}

@noinline export function checkedUnmap(id: uint32, mapMode: int32): void {
	if (mapMode == 0) { stop(`unmap on GPUBuffer ${id}, which is not mapped`); }
}

export function viewMipsRefusal(id: uint32, mipLevels: int32, baseMip: int32, mipCount: int32): string {
	if (baseMip < 0 || mipCount < 1 || baseMip + mipCount > mipLevels) {
		return `view mips ${baseMip}+${mipCount} overrun GPUTexture ${id}, which has ${mipLevels} mips`;
	}
	return "";
}

// A 3d view spans the whole volume slice stack, so it names no layer range.
export function view3dRefusal(baseLayer: int32, layerCount: int32): string {
	return baseLayer != 0 || layerCount > 1 ? "a 3d view takes no baseArrayLayer or arrayLayerCount" : "";
}

// `layerCount` is resolved (a 0 count already means the rest of the layers).
export function viewLayersRefusal(id: uint32, layers: int32, baseLayer: int32, layerCount: int32): string {
	if (baseLayer < 0 || layerCount < 1 || baseLayer + layerCount > layers) {
		return `view layers ${baseLayer}+${layerCount} overrun GPUTexture ${id}, which has ${layers} layers`;
	}
	return "";
}

// `cubeCapable` is the texture's own square, TEXTURE_BINDING, multiple-of-6 test made at creation.
export function cubeViewRefusal(id: uint32, cubeCapable: boolean, baseLayer: int32, layerCount: int32): string {
	if (!cubeCapable) {
		return `a cube view needs GPUTexture ${id} created square, with TEXTURE_BINDING and a depthOrArrayLayers multiple of 6`;
	}
	if (layerCount % 6 != 0 || baseLayer % 6 != 0) { return "a cube view takes whole cubes: baseArrayLayer and arrayLayerCount multiples of 6"; }
	return "";
}

@inline export function refuse(message: string): void {
	if (message != "") { stop(message); }
}

export function checkedViewMips(id: uint32, mipLevels: int32, baseMip: int32, mipCount: int32): void { refuse(viewMipsRefusal(id, mipLevels, baseMip, mipCount)); }
export function checkedView3d(baseLayer: int32, layerCount: int32): void { refuse(view3dRefusal(baseLayer, layerCount)); }
export function checkedViewLayers(id: uint32, layers: int32, baseLayer: int32, layerCount: int32): void { refuse(viewLayersRefusal(id, layers, baseLayer, layerCount)); }
export function checkedCubeView(id: uint32, cubeCapable: boolean, baseLayer: int32, layerCount: int32): void { refuse(cubeViewRefusal(id, cubeCapable, baseLayer, layerCount)); }

// `slices` is the depth of the 3d view's mip.
export function depthSliceRefusal(attachment: int32, slice: int32, slices: int32, baseMip: int32, textureId: uint32): string {
	if (slice < 0 || slice >= slices) {
		return `colorAttachments[${attachment}].depthSlice ${slice} is outside the ${slices} slices of mip ${baseMip} of GPUTexture ${textureId}`;
	}
	return "";
}

export function noDepthSliceRefusal(attachment: int32, slice: int32): string {
	return slice != 0 ? `colorAttachments[${attachment}].depthSlice ${slice} needs a 3d view` : "";
}

// A pass width of 0 means no attachment has set the extent yet.
export function passExtentRefusal(passWidth: int32, passHeight: int32, width: int32, height: int32): string {
	return passWidth != 0 && (passWidth != width || passHeight != height) ? "render pass attachments differ in size" : "";
}

// `attachment` is the color attachment's index, or -1 for depthStencilAttachment.
export function singleSubresourceRefusal(attachment: int32, field: string, attachable: boolean): string {
	if (attachable) { return ""; }
	const member = attachment < 0 ? `depthStencilAttachment.${field}` : `colorAttachments[${attachment}].${field}`;
	return `${member} spans several mips or layers: a render attachment is one mip of one layer`;
}

// The sizes are the color view's and the resolve view's own mip.
export function resolveTargetRefusal(
	attachment: int32,
	colorSamples: int32,
	colorWidth: int32,
	colorHeight: int32,
	resolveWidth: int32,
	resolveHeight: int32,
): string {
	if (colorSamples == 1) { return `colorAttachments[${attachment}].resolveTarget needs a multisampled view`; }
	if (resolveWidth != colorWidth || resolveHeight != colorHeight) {
		return `colorAttachments[${attachment}].resolveTarget differs in size from its multisampled view`;
	}
	return "";
}

export function checkedNoDepthSlice(attachment: int32, slice: int32): void { refuse(noDepthSliceRefusal(attachment, slice)); }
export function checkedPassExtent(passWidth: int32, passHeight: int32, width: int32, height: int32): void { refuse(passExtentRefusal(passWidth, passHeight, width, height)); }
export function checkedSingleSubresource(attachment: int32, field: string, attachable: boolean): void { refuse(singleSubresourceRefusal(attachment, field, attachable)); }

export function checkedResolveTarget(attachment: int32, colorSamples: int32, colorWidth: int32, colorHeight: int32, resolveWidth: int32, resolveHeight: int32): void {
	refuse(resolveTargetRefusal(attachment, colorSamples, colorWidth, colorHeight, resolveWidth, resolveHeight));
}

@noinline export function checkedSamplerAnisotropy(maxAnisotropy: int32, allLinear: boolean): void {
	if (maxAnisotropy > 1 && !allLinear) {
		stop("GPUSamplerDescriptor.maxAnisotropy above 1 needs linear magFilter, minFilter and mipmapFilter");
	}
}

// A lodMaxClamp of 0 means WebGPU's default of 32.
export function samplerMaxLod(lodMaxClamp: float32): float32 { return lodMaxClamp == 0 ? 32.0 : lodMaxClamp; }

@noinline export function checkedSamplerLod(lodMinClamp: float32, lodMaxClamp: float32): float32 {
	const maxLod = samplerMaxLod(lodMaxClamp);
	if (maxLod < lodMinClamp) { stop(`GPUSamplerDescriptor.lodMaxClamp ${maxLod} is below lodMinClamp ${lodMinClamp}`); }
	return maxLod;
}

export const GPU_DRAW_INDEXED_INDIRECT_STRIDE = 20;

export function dispatchIndirectRefusal(id: uint32, usage: int32, bufferSize: int64, offset: int64): string {
	if ((usage & (GPUBufferUsage.INDIRECT as int32)) == 0) { return `dispatchWorkgroupsIndirect: GPUBuffer ${id} was created without INDIRECT`; }
	if (offset < 0 || offset % 4 != 0 || offset + 12 > bufferSize) {
		return `dispatchWorkgroupsIndirect offset ${offset} is not a multiple of 4 with 12 bytes inside GPUBuffer ${id} of ${bufferSize}`;
	}
	return "";
}

@noinline export function checkedDispatchIndirect(id: uint32, usage: int32, bufferSize: int64, offset: int64): void {
	refuse(dispatchIndirectRefusal(id, usage, bufferSize, offset));
}

// `count` is the query set's size; an occlusion set cannot take timestamp writes.
@noinline export function checkedTimestampWrites(member: string, writes: GPUPassTimestampWrites, timestamp: boolean, count: int32): void {
	if (!timestamp) { stop(`${member}.querySet is an occlusion set: a timestamp set is required`); }
	const begin = writes.beginningOfPassWriteIndex;
	const end = writes.endOfPassWriteIndex;
	if (begin == end) {
		stop(`${member} writes index ${begin} at both ends: give each end its own index, or -1 (GPU_NO_QUERY_INDEX) to skip one`);
	}
	if (begin < -1 || begin >= count || end < -1 || end >= count) {
		stop(`${member} indices ${begin} and ${end} are outside the query set of ${count}`);
	}
}

export struct TimestampScale {
	multiplier: uint32;
	rightShift: uint32;
}

export function timestampScaleOf(periodNs: float32): TimestampScale {
	const upperLog2 = Math.max(Math.ceil(Math.log2(periodNs as float64)), 0.0) as uint32;
	const rightShift: uint32 = 16 - Math.min(upperLog2, 16 as uint32);
	return { multiplier: (periodNs * (((1 as uint32) << rightShift) as float32)) as uint32, rightShift };
}

// Each query resolves to 8 bytes; returns that byte length.
@noinline export function checkedResolveQuerySet(
	setCount: int32,
	firstQuery: int32,
	queryCount: int32,
	destinationId: uint32,
	destinationUsage: int32,
	destinationSize: int64,
	destinationOffset: int64,
): int64 {
	if (firstQuery < 0 || queryCount < 0 || firstQuery + queryCount > setCount) {
		stop(`resolveQuerySet ${firstQuery}+${queryCount} overruns the query set of ${setCount}`);
	}
	if ((destinationUsage & (GPUBufferUsage.QUERY_RESOLVE as int32)) == 0) {
		stop(`resolveQuerySet: GPUBuffer ${destinationId} was created without QUERY_RESOLVE`);
	}
	if (destinationOffset < 0 || destinationOffset % 256 != 0) {
		stop(`resolveQuerySet destinationOffset ${destinationOffset} is not a multiple of 256`);
	}
	const bytes = (queryCount as int64) * 8;
	if (destinationOffset + bytes > destinationSize) {
		stop(`resolveQuerySet of ${bytes} bytes at ${destinationOffset} overruns GPUBuffer ${destinationId} of ${destinationSize}`);
	}
	return bytes;
}

// What sokol's sg_query_features/limits/stats answered for Void (inventory E).
export struct GPUAdapterInfo {
	backend: GPUBackend;
	originTopLeft: boolean;
	depthZeroToOne: boolean;
	// WebGPU GPUAdapterInfo.device, from what Dawn reads: MTLDevice.name, GL_RENDERER,
	// VkPhysicalDeviceProperties.deviceName, DXGI_ADAPTER_DESC.Description; "" with no device open.
	device: string;
	// WebGPU GPUAdapterInfo.isFallbackAdapter: the device runs on the CPU, by what Dawn and wgpu read:
	// DXGI's software flag, Vulkan's CPU device type, GL_RENDERER's name.
	isFallbackAdapter: boolean;
}

// The swapchain the platform hands over at setup: WebGPU's canvas configuration, with the depth
// attachment and sample count Void's window adds (sokol's sg_environment defaults).
export struct GPUCanvasConfiguration {
	format: GPUTextureFormat;
	depthFormat: GPUTextureFormat | null;
	sampleCount: int32;
}

// Void's own queries, answered from the pools as sokol's sg_query_*_state and sg_query_stats do.
export struct GPULiveCounts {
	buffers: int32;
	textures: int32;
	views: int32;
	samplers: int32;
	shaderModules: int32;
	pipelines: int32;
}
