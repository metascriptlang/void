#include <stdio.h>
#include <string.h>
#include <webgpu/webgpu.h>
#include "wgpu.h"
#include <emscripten.h>
#include <emscripten/threading.h>

#define MAX_ENTRIES 64

static WGPUDevice device;
static WGPUQueue queue;
static WGPULimits limits;
static WGPUCommandEncoder encoder;
static WGPUCommandBuffer commands;
static WGPURenderPassEncoder pass;
static WGPUComputePassEncoder computePass;
static int32_t passWidth;
static int32_t passHeight;

static WGPUStringView text(const char *value) {
	WGPUStringView view = WGPU_STRING_VIEW_INIT;
	if (value && value[0]) {
		view.data = value;
		view.length = strlen(value);
	}
	return view;
}

int32_t wgSetup(void *native) {
	device = (WGPUDevice)native;
	queue = wgpuDeviceGetQueue(device);
	limits = (WGPULimits)WGPU_LIMITS_INIT;
	if (!queue || wgpuDeviceGetLimits(device, &limits) != WGPUStatus_Success) return 0;
	return 1;
}

void wgShutdown(void) {
	if (pass) wgpuRenderPassEncoderRelease(pass);
	if (computePass) wgpuComputePassEncoderRelease(computePass);
	if (commands) wgpuCommandBufferRelease(commands);
	if (encoder) wgpuCommandEncoderRelease(encoder);
	if (queue) wgpuQueueRelease(queue);
	pass = NULL;
	computePass = NULL;
	commands = NULL;
	encoder = NULL;
	queue = NULL;
	device = NULL;
}

int64_t wgLimit(WgLimit which) {
	switch (which) {
	case LIMIT_TEXTURE_DIMENSION_1D: return limits.maxTextureDimension1D;
	case LIMIT_TEXTURE_DIMENSION_2D: return limits.maxTextureDimension2D;
	case LIMIT_TEXTURE_DIMENSION_3D: return limits.maxTextureDimension3D;
	case LIMIT_TEXTURE_ARRAY_LAYERS: return limits.maxTextureArrayLayers;
	case LIMIT_BIND_GROUPS: return limits.maxBindGroups;
	case LIMIT_SAMPLED_TEXTURES: return limits.maxSampledTexturesPerShaderStage;
	case LIMIT_SAMPLERS: return limits.maxSamplersPerShaderStage;
	case LIMIT_STORAGE_BUFFERS: return limits.maxStorageBuffersPerShaderStage;
	case LIMIT_STORAGE_TEXTURES: return limits.maxStorageTexturesPerShaderStage;
	case LIMIT_UNIFORM_BUFFERS: return limits.maxUniformBuffersPerShaderStage;
	case LIMIT_UNIFORM_BINDING_SIZE: return (int64_t)limits.maxUniformBufferBindingSize;
	case LIMIT_STORAGE_BINDING_SIZE: return (int64_t)limits.maxStorageBufferBindingSize;
	case LIMIT_VERTEX_BUFFERS: return limits.maxVertexBuffers;
	case LIMIT_VERTEX_ATTRIBUTES: return limits.maxVertexAttributes;
	case LIMIT_COLOR_ATTACHMENTS: return limits.maxColorAttachments;
	case LIMIT_WORKGROUP_SIZE_X: return limits.maxComputeWorkgroupSizeX;
	case LIMIT_WORKGROUP_SIZE_Y: return limits.maxComputeWorkgroupSizeY;
	case LIMIT_WORKGROUP_SIZE_Z: return limits.maxComputeWorkgroupSizeZ;
	case LIMIT_WORKGROUP_INVOCATIONS: return limits.maxComputeInvocationsPerWorkgroup;
	case LIMIT_WORKGROUPS_PER_DIMENSION: return limits.maxComputeWorkgroupsPerDimension;
	case LIMIT_UNIFORM_ALIGNMENT: return limits.minUniformBufferOffsetAlignment;
	case LIMIT_STORAGE_ALIGNMENT: return limits.minStorageBufferOffsetAlignment;
	default: return -1;
	}
}
int32_t wgHasFeature(int32_t feature) {
	return wgpuDeviceHasFeature(device, (WGPUFeatureName)feature) ? 1 : 0;
}
int32_t wgAdapterIsFallback(void) {
	WGPUAdapterInfo info = WGPU_ADAPTER_INFO_INIT;
	if (wgpuDeviceGetAdapterInfo(device, &info) != WGPUStatus_Success) return 0;
	int32_t fallback = info.adapterType == WGPUAdapterType_CPU ? 1 : 0;
	wgpuAdapterInfoFreeMembers(info);
	return fallback;
}
WgView wgViewFrom(void *native) { return (WgView)native; }
void *wgTextureNative(WgTexture texture) { return texture; }

WgBuffer wgCreateBuffer(int64_t bytes, int32_t usage, const char *label) {
	WGPUBufferDescriptor desc = WGPU_BUFFER_DESCRIPTOR_INIT;
	desc.label = text(label);
	desc.usage = (WGPUBufferUsage)usage;
	desc.size = ((uint64_t)bytes + 3) & ~(uint64_t)3;
	return (WgBuffer)wgpuDeviceCreateBuffer(device, &desc);
}

void wgDestroyBuffer(WgBuffer buffer) {
	if (!buffer) return;
	wgpuBufferDestroy((WGPUBuffer)buffer);
	wgpuBufferRelease((WGPUBuffer)buffer);
}

void wgWriteBuffer(WgBuffer buffer, int64_t offset, const void *data, int64_t bytes) {
	const uint64_t whole = (uint64_t)bytes & ~(uint64_t)3;
	const uint64_t tail = (uint64_t)bytes & 3;
	if (whole > 0)
		wgpuQueueWriteBuffer(queue, (WGPUBuffer)buffer, (uint64_t)offset, data, (size_t)whole);
	if (tail > 0) {
		uint8_t padded[4] = {0};
		memcpy(padded, (const uint8_t *)data + whole, (size_t)tail);
		wgpuQueueWriteBuffer(queue, (WGPUBuffer)buffer, (uint64_t)offset + whole, padded, 4);
	}
}

static void onMapped(WGPUMapAsyncStatus status, WGPUStringView message, void *first, void *second) {
	(void)first;
	(void)second;
	if (status == WGPUMapAsyncStatus_Success || status == WGPUMapAsyncStatus_Aborted) return;
	fprintf(stderr, "void wgpu: mapAsync failed: %.*s\n", (int)message.length, message.data ? message.data : "");
}

void wgMapBuffer(WgBuffer buffer, int64_t offset, int64_t bytes) {
	WGPUBufferMapCallbackInfo answer = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
	answer.mode = WGPUCallbackMode_AllowSpontaneous;
	answer.callback = onMapped;
	wgpuBufferMapAsync((WGPUBuffer)buffer, WGPUMapMode_Read, (size_t)offset, (size_t)bytes, answer);
}

int32_t wgBufferMapState(WgBuffer buffer) {
	return (int32_t)wgpuBufferGetMapState((WGPUBuffer)buffer);
}

int32_t wgReadMapped(WgBuffer buffer, int64_t offset, void *out, int64_t bytes) {
	return wgpuBufferReadMappedRange((WGPUBuffer)buffer, (size_t)offset, out, (size_t)bytes) == WGPUStatus_Success;
}

void wgUnmapBuffer(WgBuffer buffer) {
	wgpuBufferUnmap((WGPUBuffer)buffer);
}

WgTexture wgCreateTexture(
	int32_t width,
	int32_t height,
	int32_t depthOrLayers,
	int32_t mipLevels,
	int32_t dimension,
	int32_t format,
	int32_t usage,
	int32_t sampleCount,
	const char *label) {
	WGPUTextureDescriptor desc = WGPU_TEXTURE_DESCRIPTOR_INIT;
	desc.label = text(label);
	desc.usage = (WGPUTextureUsage)usage;
	desc.dimension = (WGPUTextureDimension)dimension;
	desc.size.width = (uint32_t)width;
	desc.size.height = (uint32_t)height;
	desc.size.depthOrArrayLayers = (uint32_t)depthOrLayers;
	desc.mipLevelCount = (uint32_t)mipLevels;
	desc.format = (WGPUTextureFormat)format;
	desc.sampleCount = (uint32_t)sampleCount;
	return (WgTexture)wgpuDeviceCreateTexture(device, &desc);
}

void wgDestroyTexture(WgTexture texture) {
	if (!texture) return;
	wgpuTextureDestroy((WGPUTexture)texture);
	wgpuTextureRelease((WGPUTexture)texture);
}

void wgWriteTexture(
	WgTexture texture,
	const void *data,
	int64_t bytes,
	int64_t offset,
	int32_t bytesPerRow,
	int32_t rowsPerImage,
	int32_t mipLevel,
	int32_t x,
	int32_t y,
	int32_t z,
	int32_t width,
	int32_t height,
	int32_t depth) {
	WGPUTexelCopyTextureInfo destination = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
	destination.texture = (WGPUTexture)texture;
	destination.mipLevel = (uint32_t)mipLevel;
	destination.origin.x = (uint32_t)x;
	destination.origin.y = (uint32_t)y;
	destination.origin.z = (uint32_t)z;
	destination.aspect = WGPUTextureAspect_All;
	WGPUTexelCopyBufferLayout layout = WGPU_TEXEL_COPY_BUFFER_LAYOUT_INIT;
	layout.offset = (uint64_t)offset;
	layout.bytesPerRow = (uint32_t)bytesPerRow;
	layout.rowsPerImage = (uint32_t)rowsPerImage;
	WGPUExtent3D extent = WGPU_EXTENT_3D_INIT;
	extent.width = (uint32_t)width;
	extent.height = (uint32_t)height;
	extent.depthOrArrayLayers = (uint32_t)depth;
	wgpuQueueWriteTexture(queue, &destination, data, (size_t)bytes, &layout, &extent);
}

EM_JS_DEPS(wgExternalImage, "$WebGPU");

EM_JS(void, wgJsCopyExternalImage, (int32_t id, void *queue, void *texture, int32_t mipLevel, int32_t x, int32_t y, int32_t z, int32_t width, int32_t height), {
	WebGPU.getJsObject(queue).copyExternalImageToTexture(
		{ source: Module.voidExternalImages.get(id) },
		{ texture: WebGPU.getJsObject(texture), mipLevel: mipLevel, origin: { x: x, y: y, z: z }, premultipliedAlpha: false },
		{ width: width, height: height });
});

void wgCopyExternalImage(int32_t image, WgTexture texture, int32_t mipLevel, int32_t x, int32_t y, int32_t z, int32_t width, int32_t height) {
	wgJsCopyExternalImage(image, queue, texture, mipLevel, x, y, z, width, height);
}

void wgCopyBufferToBuffer(WgBuffer source, int64_t sourceOffset, WgBuffer destination, int64_t destinationOffset, int64_t bytes) {
	wgpuCommandEncoderCopyBufferToBuffer(
		encoder, (WGPUBuffer)source, (uint64_t)sourceOffset, (WGPUBuffer)destination, (uint64_t)destinationOffset, (uint64_t)bytes);
}

static WGPUTexelCopyTextureInfo textureInfo(WgTexture texture, int32_t mipLevel, int32_t x, int32_t y, int32_t z) {
	WGPUTexelCopyTextureInfo info = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
	info.texture = (WGPUTexture)texture;
	info.mipLevel = (uint32_t)mipLevel;
	info.origin.x = (uint32_t)x;
	info.origin.y = (uint32_t)y;
	info.origin.z = (uint32_t)z;
	info.aspect = WGPUTextureAspect_All;
	return info;
}

static WGPUTexelCopyBufferInfo bufferInfo(WgBuffer buffer, int64_t offset, int32_t bytesPerRow, int32_t rowsPerImage) {
	WGPUTexelCopyBufferInfo info = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
	info.buffer = (WGPUBuffer)buffer;
	info.layout.offset = (uint64_t)offset;
	info.layout.bytesPerRow = (uint32_t)bytesPerRow;
	info.layout.rowsPerImage = (uint32_t)rowsPerImage;
	return info;
}

static WGPUExtent3D extentOf(int32_t width, int32_t height, int32_t depth) {
	WGPUExtent3D extent = WGPU_EXTENT_3D_INIT;
	extent.width = (uint32_t)width;
	extent.height = (uint32_t)height;
	extent.depthOrArrayLayers = (uint32_t)depth;
	return extent;
}

void wgCopyBufferToTexture(
	WgBuffer buffer,
	int64_t offset,
	int32_t bytesPerRow,
	int32_t rowsPerImage,
	WgTexture texture,
	int32_t mipLevel,
	int32_t x,
	int32_t y,
	int32_t z,
	int32_t width,
	int32_t height,
	int32_t depth) {
	WGPUTexelCopyBufferInfo source = bufferInfo(buffer, offset, bytesPerRow, rowsPerImage);
	WGPUTexelCopyTextureInfo destination = textureInfo(texture, mipLevel, x, y, z);
	WGPUExtent3D extent = extentOf(width, height, depth);
	wgpuCommandEncoderCopyBufferToTexture(encoder, &source, &destination, &extent);
}

void wgCopyTextureToBuffer(
	WgTexture texture,
	int32_t mipLevel,
	int32_t x,
	int32_t y,
	int32_t z,
	WgBuffer buffer,
	int64_t offset,
	int32_t bytesPerRow,
	int32_t rowsPerImage,
	int32_t width,
	int32_t height,
	int32_t depth) {
	WGPUTexelCopyTextureInfo source = textureInfo(texture, mipLevel, x, y, z);
	WGPUTexelCopyBufferInfo destination = bufferInfo(buffer, offset, bytesPerRow, rowsPerImage);
	WGPUExtent3D extent = extentOf(width, height, depth);
	wgpuCommandEncoderCopyTextureToBuffer(encoder, &source, &destination, &extent);
}

void wgCopyTextureToTexture(
	WgTexture source,
	int32_t sourceMip,
	int32_t sourceX,
	int32_t sourceY,
	int32_t sourceZ,
	WgTexture destination,
	int32_t destinationMip,
	int32_t destinationX,
	int32_t destinationY,
	int32_t destinationZ,
	int32_t width,
	int32_t height,
	int32_t depth) {
	WGPUTexelCopyTextureInfo from = textureInfo(source, sourceMip, sourceX, sourceY, sourceZ);
	WGPUTexelCopyTextureInfo to = textureInfo(destination, destinationMip, destinationX, destinationY, destinationZ);
	WGPUExtent3D extent = extentOf(width, height, depth);
	wgpuCommandEncoderCopyTextureToTexture(encoder, &from, &to, &extent);
}

WgView wgCreateView(
	WgTexture texture,
	int32_t aspect,
	int32_t dimension,
	int32_t baseMip,
	int32_t mipCount,
	int32_t baseLayer,
	int32_t layerCount,
	const char *label) {
	WGPUTextureViewDescriptor desc = WGPU_TEXTURE_VIEW_DESCRIPTOR_INIT;
	desc.label = text(label);
	desc.dimension = (WGPUTextureViewDimension)dimension;
	desc.baseMipLevel = (uint32_t)baseMip;
	desc.mipLevelCount = (uint32_t)mipCount;
	desc.baseArrayLayer = (uint32_t)baseLayer;
	desc.arrayLayerCount = (uint32_t)layerCount;
	desc.aspect = (WGPUTextureAspect)aspect;
	return (WgView)wgpuTextureCreateView((WGPUTexture)texture, &desc);
}

void wgReleaseView(WgView view) {
	if (view) wgpuTextureViewRelease((WGPUTextureView)view);
}

WgSampler wgCreateSampler(
	int32_t addressU,
	int32_t addressV,
	int32_t addressW,
	int32_t magFilter,
	int32_t minFilter,
	int32_t mipmapFilter,
	double lodMin,
	double lodMax,
	int32_t compare,
	int32_t maxAnisotropy,
	const char *label) {
	WGPUSamplerDescriptor desc = WGPU_SAMPLER_DESCRIPTOR_INIT;
	desc.label = text(label);
	desc.addressModeU = (WGPUAddressMode)addressU;
	desc.addressModeV = (WGPUAddressMode)addressV;
	desc.addressModeW = (WGPUAddressMode)addressW;
	desc.magFilter = (WGPUFilterMode)magFilter;
	desc.minFilter = (WGPUFilterMode)minFilter;
	desc.mipmapFilter = (WGPUMipmapFilterMode)mipmapFilter;
	desc.lodMinClamp = (float)lodMin;
	desc.lodMaxClamp = (float)lodMax;
	desc.compare = (WGPUCompareFunction)compare;
	desc.maxAnisotropy = (uint16_t)maxAnisotropy;
	return (WgSampler)wgpuDeviceCreateSampler(device, &desc);
}

void wgReleaseSampler(WgSampler sampler) {
	if (sampler) wgpuSamplerRelease((WGPUSampler)sampler);
}

WgModule wgCreateModule(const char *code, const char *label) {
	WGPUShaderSourceWGSL source = WGPU_SHADER_SOURCE_WGSL_INIT;
	source.code = text(code);
	WGPUShaderModuleDescriptor desc = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
	desc.nextInChain = &source.chain;
	desc.label = text(label);
	return (WgModule)wgpuDeviceCreateShaderModule(device, &desc);
}

void wgReleaseModule(WgModule module) {
	if (module) wgpuShaderModuleRelease((WGPUShaderModule)module);
}

WgLayout wgCreateLayout(const WgLayoutEntry *entries, int32_t count, const char *label) {
	if (count > MAX_ENTRIES) return NULL;
	WGPUBindGroupLayoutEntry layoutEntries[MAX_ENTRIES];
	for (int32_t i = 0; i < count; i++) {
		const WgLayoutEntry *e = &entries[i];
		WGPUBindGroupLayoutEntry entry = WGPU_BIND_GROUP_LAYOUT_ENTRY_INIT;
		entry.binding = (uint32_t)e->binding;
		entry.visibility = (WGPUShaderStage)e->visibility;
		if (e->kind == LAYOUT_UNIFORM) {
			entry.buffer.type = WGPUBufferBindingType_Uniform;
			entry.buffer.hasDynamicOffset = 1;
		} else if (e->kind == LAYOUT_TEXTURE) {
			entry.texture.sampleType = (WGPUTextureSampleType)e->bindingType;
			entry.texture.viewDimension = (WGPUTextureViewDimension)e->viewDimension;
		} else if (e->kind == LAYOUT_STORAGE_BUFFER) {
			entry.buffer.type = (WGPUBufferBindingType)e->bindingType;
		} else if (e->kind == LAYOUT_STORAGE_TEXTURE) {
			entry.storageTexture.access = (WGPUStorageTextureAccess)e->bindingType;
			entry.storageTexture.format = (WGPUTextureFormat)e->storageFormat;
			entry.storageTexture.viewDimension = (WGPUTextureViewDimension)e->viewDimension;
		} else {
			entry.sampler.type = (WGPUSamplerBindingType)e->bindingType;
		}
		layoutEntries[i] = entry;
	}
	WGPUBindGroupLayoutDescriptor desc = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
	desc.label = text(label);
	desc.entryCount = (size_t)count;
	desc.entries = layoutEntries;
	return (WgLayout)wgpuDeviceCreateBindGroupLayout(device, &desc);
}

void wgReleaseLayout(WgLayout layout) {
	if (layout) wgpuBindGroupLayoutRelease((WGPUBindGroupLayout)layout);
}

static WGPUStencilFaceState stencilFaceOf(const WgStencilFace *face) {
	WGPUStencilFaceState state = WGPU_STENCIL_FACE_STATE_INIT;
	state.compare = (WGPUCompareFunction)face->compare;
	state.failOp = (WGPUStencilOperation)face->failOp;
	state.depthFailOp = (WGPUStencilOperation)face->depthFailOp;
	state.passOp = (WGPUStencilOperation)face->passOp;
	return state;
}

static WGPUBlendComponent blendOf(const WgBlend *blend) {
	WGPUBlendComponent component = WGPU_BLEND_COMPONENT_INIT;
	component.operation = (WGPUBlendOperation)blend->operation;
	component.srcFactor = (WGPUBlendFactor)blend->srcFactor;
	component.dstFactor = (WGPUBlendFactor)blend->dstFactor;
	return component;
}

static WGPUPipelineLayout pipelineLayoutOf(WgLayout uniformLayout, WgLayout resourceLayout, const char *label) {
	WGPUBindGroupLayout groups[2] = {
		(WGPUBindGroupLayout)uniformLayout,
		(WGPUBindGroupLayout)resourceLayout};
	WGPUPipelineLayoutDescriptor desc = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
	desc.label = text(label);
	desc.bindGroupLayoutCount = 2;
	desc.bindGroupLayouts = groups;
	return wgpuDeviceCreatePipelineLayout(device, &desc);
}

// wgpu/pipeline.ms.
void wgPipelineAnswer(int32_t ticket, WgPipeline pipeline);

static void onPipelineCompiled(
	WGPUCreatePipelineAsyncStatus status,
	WGPURenderPipeline pipeline,
	WGPUStringView message,
	void *ticket,
	void *unused) {
	(void)status;
	(void)message;
	(void)unused;
	wgPipelineAnswer((int32_t)(intptr_t)ticket, (WgPipeline)pipeline);
}

int32_t wgProcessors(void) { return emscripten_num_logical_cores(); }

// With a ticket above 0 the browser compiles the pipeline and answers later, and this returns NULL.
static WGPURenderPipeline createPipeline(
	WgModule vertex,
	const char *vertexEntry,
	WgModule fragment,
	const char *fragmentEntry,
	WgLayout uniformLayout,
	WgLayout resourceLayout,
	const WgPipelineState *state,
	const char *label,
	int32_t ticket) {
	WGPUPipelineLayout layout = pipelineLayoutOf(uniformLayout, resourceLayout, label);
	WGPURenderPipeline pipeline = NULL;
	if (layout) {
		WGPUVertexBufferLayout vertexBuffers[WG_MAX_VERTEX_BUFFERS];
		WGPUVertexAttribute vertexAttributes[WG_MAX_VERTEX_BUFFERS][WG_MAX_VERTEX_ATTRIBUTES];
		WGPUColorTargetState colorTargets[WG_MAX_COLOR_ATTACHMENTS];
		WGPUBlendState blendStates[WG_MAX_COLOR_ATTACHMENTS];
		WGPUDepthStencilState depthStencil;
		memset(vertexBuffers, 0, sizeof(vertexBuffers));
		memset(colorTargets, 0, sizeof(colorTargets));
		for (int32_t b = 0; b < state->bufferCount; b++) {
			const WgVertexBuffer *buffer = &state->buffers[b];
			if (buffer->arrayStride == 0 && buffer->attributeCount == 0) continue;
			vertexBuffers[b].arrayStride = (uint64_t)buffer->arrayStride;
			vertexBuffers[b].stepMode = (WGPUVertexStepMode)buffer->stepMode;
			vertexBuffers[b].attributeCount = (size_t)buffer->attributeCount;
			vertexBuffers[b].attributes = vertexAttributes[b];
			for (int32_t a = 0; a < buffer->attributeCount; a++) {
				vertexAttributes[b][a].format = (WGPUVertexFormat)buffer->attributes[a].format;
				vertexAttributes[b][a].offset = (uint64_t)buffer->attributes[a].offset;
				vertexAttributes[b][a].shaderLocation = (uint32_t)buffer->attributes[a].shaderLocation;
			}
		}
		for (int32_t i = 0; i < state->targetCount; i++) {
			const WgColorTarget *t = &state->targets[i];
			if (t->format == 0) continue;
			WGPUColorTargetState target = WGPU_COLOR_TARGET_STATE_INIT;
			target.format = (WGPUTextureFormat)t->format;
			target.writeMask = (WGPUColorWriteMask)t->writeMask;
			if (t->blendEnabled) {
				blendStates[i].color = blendOf(&t->color);
				blendStates[i].alpha = blendOf(&t->alpha);
				target.blend = &blendStates[i];
			}
			colorTargets[i] = target;
		}
		WGPURenderPipelineDescriptor desc = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
		desc.label = text(label);
		desc.layout = layout;
		desc.vertex.module = (WGPUShaderModule)vertex;
		desc.vertex.entryPoint = text(vertexEntry);
		desc.vertex.bufferCount = (size_t)state->bufferCount;
		desc.vertex.buffers = vertexBuffers;
		desc.primitive.topology = (WGPUPrimitiveTopology)state->topology;
		desc.primitive.stripIndexFormat = (WGPUIndexFormat)state->stripIndexFormat;
		desc.primitive.cullMode = (WGPUCullMode)state->cullMode;
		desc.primitive.frontFace = (WGPUFrontFace)state->frontFace;
		desc.primitive.unclippedDepth = state->unclippedDepth != 0;
		if (state->depthStencil.format != WGPUTextureFormat_Undefined) {
			depthStencil = (WGPUDepthStencilState)WGPU_DEPTH_STENCIL_STATE_INIT;
			depthStencil.format = (WGPUTextureFormat)state->depthStencil.format;
			depthStencil.depthWriteEnabled =
				state->depthStencil.writeEnabled ? WGPUOptionalBool_True : WGPUOptionalBool_False;
			depthStencil.depthCompare = (WGPUCompareFunction)state->depthStencil.compare;
			depthStencil.stencilReadMask = (uint32_t)state->depthStencil.stencilReadMask;
			depthStencil.stencilWriteMask = (uint32_t)state->depthStencil.stencilWriteMask;
			depthStencil.depthBias = state->depthStencil.bias;
			depthStencil.depthBiasSlopeScale = (float)state->depthStencil.biasSlopeScale;
			depthStencil.depthBiasClamp = (float)state->depthStencil.biasClamp;
			depthStencil.stencilFront = stencilFaceOf(&state->depthStencil.front);
			depthStencil.stencilBack = stencilFaceOf(&state->depthStencil.back);
			desc.depthStencil = &depthStencil;
		}
		desc.multisample.count = (uint32_t)state->sampleCount;
		WGPUFragmentState fragmentState = WGPU_FRAGMENT_STATE_INIT;
		fragmentState.module = (WGPUShaderModule)fragment;
		fragmentState.entryPoint = text(fragmentEntry);
		fragmentState.targetCount = (size_t)state->targetCount;
		fragmentState.targets = colorTargets;
		desc.fragment = &fragmentState;
		if (ticket > 0) {
			WGPUCreateRenderPipelineAsyncCallbackInfo answer = WGPU_CREATE_RENDER_PIPELINE_ASYNC_CALLBACK_INFO_INIT;
			answer.mode = WGPUCallbackMode_AllowSpontaneous;
			answer.callback = onPipelineCompiled;
			answer.userdata1 = (void *)(intptr_t)ticket;
			wgpuDeviceCreateRenderPipelineAsync(device, &desc, answer);
		} else {
			pipeline = wgpuDeviceCreateRenderPipeline(device, &desc);
		}
		wgpuPipelineLayoutRelease(layout);
	} else if (ticket > 0) {
		wgPipelineAnswer(ticket, NULL);
	}
	return pipeline;
}

WgPipeline wgCreatePipeline(
	WgModule vertex,
	const char *vertexEntry,
	WgModule fragment,
	const char *fragmentEntry,
	WgLayout uniformLayout,
	WgLayout resourceLayout,
	const WgPipelineState *state,
	const char *label) {
	return (WgPipeline)createPipeline(vertex, vertexEntry, fragment, fragmentEntry, uniformLayout, resourceLayout, state, label, 0);
}

void wgAskPipeline(
	WgModule vertex,
	const char *vertexEntry,
	WgModule fragment,
	const char *fragmentEntry,
	WgLayout uniformLayout,
	WgLayout resourceLayout,
	const WgPipelineState *state,
	const char *label,
	int32_t ticket) {
	createPipeline(vertex, vertexEntry, fragment, fragmentEntry, uniformLayout, resourceLayout, state, label, ticket);
}

void wgReleasePipeline(WgPipeline pipeline) {
	if (pipeline) wgpuRenderPipelineRelease((WGPURenderPipeline)pipeline);
}

WgPipeline wgCreateComputePipeline(
	WgModule module,
	const char *entry,
	WgLayout uniformLayout,
	WgLayout resourceLayout,
	const char *label) {
	WGPUPipelineLayout layout = pipelineLayoutOf(uniformLayout, resourceLayout, label);
	WGPUComputePipeline pipeline = NULL;
	if (layout) {
		WGPUComputePipelineDescriptor desc = WGPU_COMPUTE_PIPELINE_DESCRIPTOR_INIT;
		desc.label = text(label);
		desc.layout = layout;
		desc.compute.module = (WGPUShaderModule)module;
		desc.compute.entryPoint = text(entry);
		pipeline = wgpuDeviceCreateComputePipeline(device, &desc);
		wgpuPipelineLayoutRelease(layout);
	}
	return (WgPipeline)pipeline;
}

void wgReleaseComputePipeline(WgPipeline pipeline) {
	if (pipeline) wgpuComputePipelineRelease((WGPUComputePipeline)pipeline);
}

WgBindGroup wgCreateBindGroup(
	WgLayout layout,
	int32_t count,
	const int32_t *bindings,
	const WgBuffer *buffers,
	const int64_t *ranges,
	const WgView *views,
	const WgSampler *samplers,
	const char *label) {
	if (count > MAX_ENTRIES) return NULL;
	WGPUBindGroupEntry entries[MAX_ENTRIES];
	for (int32_t i = 0; i < count; i++) {
		WGPUBindGroupEntry entry = WGPU_BIND_GROUP_ENTRY_INIT;
		entry.binding = (uint32_t)bindings[i];
		entry.buffer = (WGPUBuffer)buffers[i];
		if (buffers[i]) {
			entry.offset = (uint64_t)ranges[i * 2];
			entry.size = (uint64_t)ranges[i * 2 + 1];
		}
		entry.textureView = (WGPUTextureView)views[i];
		entry.sampler = (WGPUSampler)samplers[i];
		entries[i] = entry;
	}
	WGPUBindGroupDescriptor desc = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
	desc.label = text(label);
	desc.layout = (WGPUBindGroupLayout)layout;
	desc.entryCount = (size_t)count;
	desc.entries = entries;
	return (WgBindGroup)wgpuDeviceCreateBindGroup(device, &desc);
}

void wgReleaseBindGroup(WgBindGroup group) {
	if (group) wgpuBindGroupRelease((WGPUBindGroup)group);
}

int32_t wgBeginEncoder(void) {
	if (encoder) return 0;
	WGPUCommandEncoderDescriptor desc = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
	encoder = wgpuDeviceCreateCommandEncoder(device, &desc);
	return encoder ? 1 : 0;
}

static WGPUPassTimestampWrites timestampWrites(WgQuerySet set, int32_t begin, int32_t end) {
	WGPUPassTimestampWrites writes = WGPU_PASS_TIMESTAMP_WRITES_INIT;
	writes.querySet = (WGPUQuerySet)set;
	writes.beginningOfPassWriteIndex = begin < 0 ? WGPU_QUERY_SET_INDEX_UNDEFINED : (uint32_t)begin;
	writes.endOfPassWriteIndex = end < 0 ? WGPU_QUERY_SET_INDEX_UNDEFINED : (uint32_t)end;
	return writes;
}

int32_t wgBeginPass(
	const WgRenderPass *descriptor,
	const char *label,
	WgQuerySet occlusionSet,
	WgQuerySet timestampSet) {
	passWidth = descriptor->width;
	passHeight = descriptor->height;
	WGPURenderPassColorAttachment colorAttachments[WG_MAX_COLOR_ATTACHMENTS];
	for (int32_t i = 0; i < descriptor->colorCount; i++) {
		const WgColorAttachment *color = &descriptor->colors[i];
		WGPURenderPassColorAttachment attachment = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
		if (color->depthSlice >= 0) attachment.depthSlice = (uint32_t)color->depthSlice;
		attachment.view = (WGPUTextureView)color->view;
		attachment.resolveTarget = (WGPUTextureView)color->resolveTarget;
		if (color->view) {
			attachment.loadOp = (WGPULoadOp)color->loadOp;
			attachment.storeOp = (WGPUStoreOp)color->storeOp;
		}
		attachment.clearValue.r = color->clear[0];
		attachment.clearValue.g = color->clear[1];
		attachment.clearValue.b = color->clear[2];
		attachment.clearValue.a = color->clear[3];
		colorAttachments[i] = attachment;
	}
	const WgDepthAttachment *depth = &descriptor->depth;
	WGPURenderPassDepthStencilAttachment depthAttachment =
		WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
	if (depth->view) {
		depthAttachment.view = (WGPUTextureView)depth->view;
		depthAttachment.depthLoadOp = (WGPULoadOp)depth->depthLoadOp;
		depthAttachment.depthStoreOp = (WGPUStoreOp)depth->depthStoreOp;
		depthAttachment.depthClearValue = (float)depth->depthClear;
		if (depth->hasStencil) {
			depthAttachment.stencilLoadOp = (WGPULoadOp)depth->stencilLoadOp;
			depthAttachment.stencilStoreOp = (WGPUStoreOp)depth->stencilStoreOp;
			depthAttachment.stencilClearValue = (uint32_t)depth->stencilClear;
		}
	}
	WGPURenderPassDescriptor desc = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
	desc.label = text(label);
	desc.occlusionQuerySet = (WGPUQuerySet)occlusionSet;
	WGPUPassTimestampWrites writes =
		timestampWrites(timestampSet, descriptor->timestampBegin, descriptor->timestampEnd);
	if (timestampSet) desc.timestampWrites = &writes;
	desc.colorAttachmentCount = (size_t)descriptor->colorCount;
	desc.colorAttachments = colorAttachments;
	if (depth->view) desc.depthStencilAttachment = &depthAttachment;
	pass = wgpuCommandEncoderBeginRenderPass(encoder, &desc);
	return pass ? 1 : 0;
}

void wgEndPass(void) {
	wgpuRenderPassEncoderEnd(pass);
	wgpuRenderPassEncoderRelease(pass);
	pass = NULL;
}

int32_t wgFinish(void) {
	WGPUCommandBufferDescriptor desc = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
	commands = wgpuCommandEncoderFinish(encoder, &desc);
	wgpuCommandEncoderRelease(encoder);
	encoder = NULL;
	return commands ? 1 : 0;
}

void wgSubmit(void) {
	wgpuQueueSubmit(queue, 1, &commands);
	wgpuCommandBufferRelease(commands);
	commands = NULL;
}

void wgSetPipeline(WgPipeline pipeline) {
	wgpuRenderPassEncoderSetPipeline(pass, (WGPURenderPipeline)pipeline);
}

void wgSetVertexBuffer(int32_t slot, WgBuffer buffer, int64_t offset) {
	wgpuRenderPassEncoderSetVertexBuffer(
		pass,
		(uint32_t)slot,
		(WGPUBuffer)buffer,
		(uint64_t)offset,
		WGPU_WHOLE_SIZE);
}

void wgSetIndexBuffer(WgBuffer buffer, int32_t format, int64_t offset) {
	wgpuRenderPassEncoderSetIndexBuffer(
		pass,
		(WGPUBuffer)buffer,
		(WGPUIndexFormat)format,
		(uint64_t)offset,
		WGPU_WHOLE_SIZE);
}

void wgSetBindGroup(int32_t index, WgBindGroup group, int32_t dynamicCount, const uint32_t *offsets) {
	wgpuRenderPassEncoderSetBindGroup(
		pass,
		(uint32_t)index,
		(WGPUBindGroup)group,
		(size_t)dynamicCount,
		offsets);
}

void wgSetScissorRect(int32_t x, int32_t y, int32_t width, int32_t height) {
	x = x < 0 ? 0 : (x > passWidth - 1 ? passWidth - 1 : x);
	y = y < 0 ? 0 : (y > passHeight - 1 ? passHeight - 1 : y);
	if (x + width > passWidth) width = passWidth - x;
	if (y + height > passHeight) height = passHeight - y;
	if (width < 1) width = 1;
	if (height < 1) height = 1;
	wgpuRenderPassEncoderSetScissorRect(
		pass,
		(uint32_t)x,
		(uint32_t)y,
		(uint32_t)width,
		(uint32_t)height);
}

void wgSetViewport(double x, double y, double width, double height, double minDepth, double maxDepth) {
	wgpuRenderPassEncoderSetViewport(
		pass,
		(float)x,
		(float)y,
		(float)width,
		(float)height,
		(float)minDepth,
		(float)maxDepth);
}

void wgSetBlendConstant(double r, double g, double b, double a) {
	WGPUColor color = {r, g, b, a};
	wgpuRenderPassEncoderSetBlendConstant(pass, &color);
}

void wgSetStencilReference(uint32_t reference) {
	wgpuRenderPassEncoderSetStencilReference(pass, reference);
}

void wgDraw(
	int32_t vertexCount,
	int32_t instanceCount,
	int32_t firstVertex,
	int32_t firstInstance) {
	wgpuRenderPassEncoderDraw(
		pass,
		(uint32_t)vertexCount,
		(uint32_t)instanceCount,
		(uint32_t)firstVertex,
		(uint32_t)firstInstance);
}

void wgDrawIndexed(
	int32_t indexCount,
	int32_t instanceCount,
	int32_t firstIndex,
	int32_t baseVertex,
	int32_t firstInstance) {
	wgpuRenderPassEncoderDrawIndexed(
		pass,
		(uint32_t)indexCount,
		(uint32_t)instanceCount,
		(uint32_t)firstIndex,
		baseVertex,
		(uint32_t)firstInstance);
}

void wgDrawIndexedIndirect(WgBuffer buffer, int64_t offset) {
	wgpuRenderPassEncoderDrawIndexedIndirect(pass, (WGPUBuffer)buffer, (uint64_t)offset);
}

int32_t wgBeginComputePass(const char *label, WgQuerySet timestampSet, int32_t timestampBegin, int32_t timestampEnd) {
	WGPUComputePassDescriptor desc = WGPU_COMPUTE_PASS_DESCRIPTOR_INIT;
	desc.label = text(label);
	WGPUPassTimestampWrites writes = timestampWrites(timestampSet, timestampBegin, timestampEnd);
	if (timestampSet) desc.timestampWrites = &writes;
	computePass = wgpuCommandEncoderBeginComputePass(encoder, &desc);
	return computePass ? 1 : 0;
}

void wgEndComputePass(void) {
	wgpuComputePassEncoderEnd(computePass);
	wgpuComputePassEncoderRelease(computePass);
	computePass = NULL;
}

void wgSetComputePipeline(WgPipeline pipeline) {
	wgpuComputePassEncoderSetPipeline(computePass, (WGPUComputePipeline)pipeline);
}

void wgSetComputeBindGroup(int32_t index, WgBindGroup group, int32_t dynamicCount, const uint32_t *offsets) {
	wgpuComputePassEncoderSetBindGroup(
		computePass,
		(uint32_t)index,
		(WGPUBindGroup)group,
		(size_t)dynamicCount,
		offsets);
}

void wgDispatch(int32_t x, int32_t y, int32_t z) {
	wgpuComputePassEncoderDispatchWorkgroups(computePass, (uint32_t)x, (uint32_t)y, (uint32_t)z);
}

void wgDispatchIndirect(WgBuffer buffer, int64_t offset) {
	wgpuComputePassEncoderDispatchWorkgroupsIndirect(computePass, (WGPUBuffer)buffer, (uint64_t)offset);
}

WgQuerySet wgCreateQuerySet(int32_t timestamp, int32_t count, const char *label) {
	WGPUQuerySetDescriptor desc = WGPU_QUERY_SET_DESCRIPTOR_INIT;
	desc.label = text(label);
	desc.type = timestamp ? WGPUQueryType_Timestamp : WGPUQueryType_Occlusion;
	desc.count = (uint32_t)count;
	return (WgQuerySet)wgpuDeviceCreateQuerySet(device, &desc);
}

void wgDestroyQuerySet(WgQuerySet querySet) {
	if (!querySet) return;
	wgpuQuerySetDestroy((WGPUQuerySet)querySet);
	wgpuQuerySetRelease((WGPUQuerySet)querySet);
}

void wgResolveQuerySet(WgQuerySet querySet, int32_t first, int32_t count, WgBuffer destination, int64_t offset) {
	wgpuCommandEncoderResolveQuerySet(
		encoder, (WGPUQuerySet)querySet, (uint32_t)first, (uint32_t)count, (WGPUBuffer)destination, (uint64_t)offset);
}

void wgBeginOcclusionQuery(int32_t index) { wgpuRenderPassEncoderBeginOcclusionQuery(pass, (uint32_t)index); }
void wgEndOcclusionQuery(void) { wgpuRenderPassEncoderEndOcclusionQuery(pass); }

void wgPushDebugGroup(const char *label) {
	if (pass) wgpuRenderPassEncoderPushDebugGroup(pass, text(label));
	else if (computePass) wgpuComputePassEncoderPushDebugGroup(computePass, text(label));
	else wgpuCommandEncoderPushDebugGroup(encoder, text(label));
}

void wgPopDebugGroup(void) {
	if (pass) wgpuRenderPassEncoderPopDebugGroup(pass);
	else if (computePass) wgpuComputePassEncoderPopDebugGroup(computePass);
	else wgpuCommandEncoderPopDebugGroup(encoder);
}

void wgInsertDebugMarker(const char *label) {
	if (pass) wgpuRenderPassEncoderInsertDebugMarker(pass, text(label));
	else if (computePass) wgpuComputePassEncoderInsertDebugMarker(computePass, text(label));
	else wgpuCommandEncoderInsertDebugMarker(encoder, text(label));
}
