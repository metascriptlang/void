#pragma once
#include <stdint.h>

#define WG_MAX_VERTEX_BUFFERS 2
#define WG_MAX_VERTEX_ATTRIBUTES 16
#define WG_MAX_COLOR_ATTACHMENTS 4

typedef enum WgLimit {
	LIMIT_TEXTURE_DIMENSION_1D,
	LIMIT_TEXTURE_DIMENSION_2D,
	LIMIT_TEXTURE_DIMENSION_3D,
	LIMIT_TEXTURE_ARRAY_LAYERS,
	LIMIT_BIND_GROUPS,
	LIMIT_SAMPLED_TEXTURES,
	LIMIT_SAMPLERS,
	LIMIT_STORAGE_BUFFERS,
	LIMIT_STORAGE_TEXTURES,
	LIMIT_UNIFORM_BUFFERS,
	LIMIT_UNIFORM_BINDING_SIZE,
	LIMIT_STORAGE_BINDING_SIZE,
	LIMIT_VERTEX_BUFFERS,
	LIMIT_VERTEX_ATTRIBUTES,
	LIMIT_COLOR_ATTACHMENTS,
	LIMIT_WORKGROUP_SIZE_X,
	LIMIT_WORKGROUP_SIZE_Y,
	LIMIT_WORKGROUP_SIZE_Z,
	LIMIT_WORKGROUP_INVOCATIONS,
	LIMIT_WORKGROUPS_PER_DIMENSION,
	LIMIT_UNIFORM_ALIGNMENT,
	LIMIT_STORAGE_ALIGNMENT
} WgLimit;

typedef enum WgLayoutKind {
	LAYOUT_UNIFORM,
	LAYOUT_TEXTURE,
	LAYOUT_SAMPLER,
	LAYOUT_STORAGE_BUFFER,
	LAYOUT_STORAGE_TEXTURE
} WgLayoutKind;

typedef struct WgBufferImpl *WgBuffer;
typedef struct WgTextureImpl *WgTexture;
typedef struct WgViewImpl *WgView;
typedef struct WgSamplerImpl *WgSampler;
typedef struct WgModuleImpl *WgModule;
typedef struct WgLayoutImpl *WgLayout;
typedef struct WgPipelineImpl *WgPipeline;
typedef struct WgBindGroupImpl *WgBindGroup;
typedef struct WgQuerySetImpl *WgQuerySet;

typedef struct WgLayoutEntry {
	int32_t binding;
	WgLayoutKind kind;
	int32_t visibility;
	int32_t bindingType;
	int32_t viewDimension;
	int32_t storageFormat;
} WgLayoutEntry;

typedef struct WgVertexAttribute {
	int32_t format;
	int32_t offset;
	int32_t shaderLocation;
} WgVertexAttribute;

typedef struct WgVertexBuffer {
	int32_t arrayStride;
	int32_t stepMode;
	int32_t attributeCount;
	WgVertexAttribute attributes[WG_MAX_VERTEX_ATTRIBUTES];
} WgVertexBuffer;

typedef struct WgBlend {
	int32_t operation;
	int32_t srcFactor;
	int32_t dstFactor;
} WgBlend;

typedef struct WgColorTarget {
	int32_t format;
	int32_t writeMask;
	int32_t blendEnabled;
	WgBlend color;
	WgBlend alpha;
} WgColorTarget;

typedef struct WgStencilFace {
	int32_t compare;
	int32_t failOp;
	int32_t depthFailOp;
	int32_t passOp;
} WgStencilFace;

typedef struct WgDepthStencil {
	int32_t format;
	int32_t writeEnabled;
	int32_t compare;
	int32_t stencilReadMask;
	int32_t stencilWriteMask;
	int32_t bias;
	double biasSlopeScale;
	double biasClamp;
	WgStencilFace front;
	WgStencilFace back;
} WgDepthStencil;

typedef struct WgPipelineState {
	int32_t topology;
	int32_t stripIndexFormat;
	int32_t cullMode;
	int32_t frontFace;
	int32_t unclippedDepth;
	int32_t sampleCount;
	int32_t bufferCount;
	WgVertexBuffer buffers[WG_MAX_VERTEX_BUFFERS];
	int32_t targetCount;
	WgColorTarget targets[WG_MAX_COLOR_ATTACHMENTS];
	WgDepthStencil depthStencil;
} WgPipelineState;

typedef struct WgColorAttachment {
	WgView view;
	WgView resolveTarget;
	int32_t loadOp;
	int32_t storeOp;
	int32_t depthSlice;
	double clear[4];
} WgColorAttachment;

typedef struct WgDepthAttachment {
	WgView view;
	int32_t hasStencil;
	int32_t depthLoadOp;
	int32_t depthStoreOp;
	int32_t stencilLoadOp;
	int32_t stencilStoreOp;
	int32_t stencilClear;
	double depthClear;
} WgDepthAttachment;

typedef struct WgRenderPass {
	int32_t width;
	int32_t height;
	int32_t colorCount;
	WgColorAttachment colors[WG_MAX_COLOR_ATTACHMENTS];
	WgDepthAttachment depth;
	int32_t timestampBegin;
	int32_t timestampEnd;
} WgRenderPass;

int32_t wgSetup(void *device);
void wgShutdown(void);
int64_t wgLimit(WgLimit which);
int32_t wgHasFeature(int32_t feature);
int32_t wgAdapterIsFallback(void);
WgView wgViewFrom(void *native);
void *wgTextureNative(WgTexture texture);

WgBuffer wgCreateBuffer(int64_t bytes, int32_t usage, const char *label);
void wgDestroyBuffer(WgBuffer buffer);
void wgWriteBuffer(WgBuffer buffer, int64_t offset, const void *data, int64_t bytes);
void wgMapBuffer(WgBuffer buffer, int64_t offset, int64_t bytes);
int32_t wgBufferMapState(WgBuffer buffer);
int32_t wgReadMapped(WgBuffer buffer, int64_t offset, void *out, int64_t bytes);
void wgUnmapBuffer(WgBuffer buffer);

WgTexture wgCreateTexture(
	int32_t width,
	int32_t height,
	int32_t depthOrLayers,
	int32_t mipLevels,
	int32_t dimension,
	int32_t format,
	int32_t usage,
	int32_t sampleCount,
	const char *label);
void wgDestroyTexture(WgTexture texture);
void wgCopyExternalImage(int32_t image, WgTexture texture, int32_t mipLevel, int32_t x, int32_t y, int32_t z, int32_t width, int32_t height);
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
	int32_t depth);
void wgCopyBufferToBuffer(WgBuffer source, int64_t sourceOffset, WgBuffer destination, int64_t destinationOffset, int64_t bytes);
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
	int32_t depth);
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
	int32_t depth);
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
	int32_t depth);
WgView wgCreateView(
	WgTexture texture,
	int32_t aspect,
	int32_t dimension,
	int32_t baseMip,
	int32_t mipCount,
	int32_t baseLayer,
	int32_t layerCount,
	const char *label);
void wgReleaseView(WgView view);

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
	const char *label);
void wgReleaseSampler(WgSampler sampler);

WgModule wgCreateModule(const char *code, const char *label);
void wgReleaseModule(WgModule module);

WgLayout wgCreateLayout(const WgLayoutEntry *entries, int32_t count, const char *label);
void wgReleaseLayout(WgLayout layout);

WgPipeline wgCreatePipeline(
	WgModule vertex,
	const char *vertexEntry,
	WgModule fragment,
	const char *fragmentEntry,
	WgLayout uniformLayout,
	WgLayout resourceLayout,
	const WgPipelineState *state,
	const char *label);
// Compiles what wgCreatePipeline(the same) would make while the page goes on. `ticket` counts up
// from 1. It ends with one call of wgpu/pipeline.ms wgPipelineAnswer, which owns the pipeline: NULL
// where the compile failed.
void wgAskPipeline(
	WgModule vertex,
	const char *vertexEntry,
	WgModule fragment,
	const char *fragmentEntry,
	WgLayout uniformLayout,
	WgLayout resourceLayout,
	const WgPipelineState *state,
	const char *label,
	int32_t ticket);
int32_t wgProcessors(void);
void wgReleasePipeline(WgPipeline pipeline);
WgPipeline wgCreateComputePipeline(
	WgModule module,
	const char *entry,
	WgLayout uniformLayout,
	WgLayout resourceLayout,
	const char *label);
void wgReleaseComputePipeline(WgPipeline pipeline);

WgBindGroup wgCreateBindGroup(
	WgLayout layout,
	int32_t count,
	const int32_t *bindings,
	const WgBuffer *buffers,
	const int64_t *ranges,
	const WgView *views,
	const WgSampler *samplers,
	const char *label);
void wgReleaseBindGroup(WgBindGroup group);

int32_t wgBeginEncoder(void);
int32_t wgBeginPass(
	const WgRenderPass *descriptor,
	const char *label,
	WgQuerySet occlusionSet,
	WgQuerySet timestampSet);
void wgEndPass(void);
int32_t wgFinish(void);
void wgSubmit(void);
void wgSetPipeline(WgPipeline pipeline);
void wgSetVertexBuffer(int32_t slot, WgBuffer buffer, int64_t offset);
void wgSetIndexBuffer(WgBuffer buffer, int32_t format, int64_t offset);
void wgSetBindGroup(int32_t index, WgBindGroup group, int32_t dynamicCount, const uint32_t *offsets);
void wgSetScissorRect(int32_t x, int32_t y, int32_t width, int32_t height);
void wgSetViewport(double x, double y, double width, double height, double minDepth, double maxDepth);
void wgSetBlendConstant(double r, double g, double b, double a);
void wgSetStencilReference(uint32_t reference);
void wgDraw(int32_t vertexCount, int32_t instanceCount, int32_t firstVertex, int32_t firstInstance);
void wgDrawIndexed(
	int32_t indexCount,
	int32_t instanceCount,
	int32_t firstIndex,
	int32_t baseVertex,
	int32_t firstInstance);
void wgDrawIndexedIndirect(WgBuffer buffer, int64_t offset);

int32_t wgBeginComputePass(const char *label, WgQuerySet timestampSet, int32_t timestampBegin, int32_t timestampEnd);
void wgEndComputePass(void);
void wgSetComputePipeline(WgPipeline pipeline);
void wgSetComputeBindGroup(int32_t index, WgBindGroup group, int32_t dynamicCount, const uint32_t *offsets);
void wgDispatch(int32_t x, int32_t y, int32_t z);
void wgDispatchIndirect(WgBuffer buffer, int64_t offset);

WgQuerySet wgCreateQuerySet(int32_t timestamp, int32_t count, const char *label);
void wgDestroyQuerySet(WgQuerySet querySet);
void wgResolveQuerySet(WgQuerySet querySet, int32_t first, int32_t count, WgBuffer destination, int64_t offset);
void wgBeginOcclusionQuery(int32_t index);
void wgEndOcclusionQuery(void);

void wgPushDebugGroup(const char *label);
void wgPopDebugGroup(void);
void wgInsertDebugMarker(const char *label);

