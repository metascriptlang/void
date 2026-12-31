#pragma once
#include <stdint.h>

typedef struct MtlDeviceImpl *MtlDevice;
typedef struct MtlQueueImpl *MtlQueue;
typedef struct MtlBufferImpl *MtlBuffer;
typedef struct MtlTextureImpl *MtlTexture;
typedef struct MtlSamplerImpl *MtlSampler;
typedef struct MtlLibraryImpl *MtlLibrary;
typedef struct MtlFunctionImpl *MtlFunction;
typedef struct MtlPipelineImpl *MtlPipeline;
typedef struct MtlDepthStateImpl *MtlDepthState;
typedef struct MtlCommandBufferImpl *MtlCommandBuffer;
typedef struct MtlEncoderImpl *MtlEncoder;
typedef struct MtlComputePipelineImpl *MtlComputePipeline;
typedef struct MtlSampleBufferImpl *MtlSampleBuffer;

MtlDevice mtlDeviceFrom(void *native);
void mtlReleaseDevice(MtlDevice device);
int32_t mtlUsesSharedStorage(MtlDevice device);
const char *mtlDeviceName(MtlDevice device);
int32_t mtlSupportsSampleCount(MtlDevice device, int32_t count);
MtlQueue mtlNewCommandQueue(MtlDevice device);
void mtlReleaseQueue(MtlQueue queue);
MtlTexture mtlTextureFrom(void *native);
void *mtlTextureNative(MtlTexture texture);
void *mtlQueueNative(MtlQueue queue);
// The queue of the last frame submitted, on a watch alone.
void *mtlSubmittedQueue(void);
void *mtlCommandBufferNative(MtlCommandBuffer commandBuffer);

void mtlFrameSemaphoreCreate(int32_t framesInFlight);
void mtlFrameSemaphoreWaitAll(void);
MtlCommandBuffer mtlBeginCommandBuffer(MtlQueue queue);
void mtlTakeTurn(MtlCommandBuffer commandBuffer);
MtlCommandBuffer mtlBeginUploadCommandBuffer(MtlQueue queue);
void mtlCommitUploads(MtlCommandBuffer commandBuffer, int64_t frame);
void mtlCommitFrame(MtlCommandBuffer commandBuffer, int64_t frame);
int64_t mtlPendingReleases(void);
void mtlReleaseAllPending(void);
void mtlKeepUntilFrameDone(MtlTexture texture);
int32_t mtlWaitFrame(int64_t frame);
int32_t mtlFramesDone(int64_t frame);
int64_t mtlWaitedFrame(void);
void mtlForgetSubmitted(void);

MtlBuffer mtlNewBuffer(MtlDevice device, int64_t bytes, int32_t shared);
MtlBuffer mtlNewMappableBuffer(MtlDevice device, int64_t bytes, int32_t writable);
void mtlWriteStaging(MtlBuffer staging, int64_t at, const void *data, int64_t from, int64_t bytes);
void mtlCopyOut(MtlBuffer buffer, int64_t offset, void *bytes, int64_t length);
void mtlCopyIn(MtlBuffer buffer, int64_t offset, const void *bytes, int64_t length);
void mtlReleaseBuffer(MtlBuffer buffer);
void mtlWriteBuffer(MtlBuffer buffer, int64_t offset, void *data, int64_t bytes, int32_t managed);

MtlTexture mtlNewTexture(
	MtlDevice device,
	int32_t width,
	int32_t height,
	int32_t depthOrLayers,
	int32_t mipLevels,
	int32_t textureType,
	int32_t pixelFormat,
	int32_t sampleCount,
	int32_t renderTarget,
	int32_t storage);
MtlTexture mtlNewTextureView(
	MtlTexture texture,
	int32_t pixelFormat,
	int32_t textureType,
	int32_t baseMip,
	int32_t mipCount,
	int32_t baseLayer,
	int32_t layerCount);
void mtlReleaseTexture(MtlTexture texture);
void mtlBlitBufferToBuffer(MtlCommandBuffer commandBuffer, MtlBuffer source, int64_t sourceOffset, MtlBuffer destination, int64_t destinationOffset, int64_t size);
void mtlBlitBufferToTexture(
	MtlCommandBuffer commandBuffer,
	MtlBuffer source,
	int64_t sourceOffset,
	int32_t bytesPerRow,
	int32_t bytesPerImage,
	int32_t width,
	int32_t height,
	int32_t depth,
	MtlTexture destination,
	int32_t slice,
	int32_t level,
	int32_t x,
	int32_t y,
	int32_t z);
void mtlBlitTextureToBuffer(
	MtlCommandBuffer commandBuffer,
	MtlTexture source,
	int32_t slice,
	int32_t level,
	int32_t x,
	int32_t y,
	int32_t z,
	int32_t width,
	int32_t height,
	int32_t depth,
	MtlBuffer destination,
	int64_t destinationOffset,
	int32_t bytesPerRow,
	int32_t bytesPerImage);
void mtlBlitTextureToTexture(
	MtlCommandBuffer commandBuffer,
	MtlTexture source,
	int32_t sourceSlice,
	int32_t sourceLevel,
	int32_t sourceX,
	int32_t sourceY,
	int32_t sourceZ,
	int32_t width,
	int32_t height,
	int32_t depth,
	MtlTexture destination,
	int32_t destinationSlice,
	int32_t destinationLevel,
	int32_t destinationX,
	int32_t destinationY,
	int32_t destinationZ);

MtlSampler mtlNewSampler(
	MtlDevice device,
	int32_t minFilter,
	int32_t magFilter,
	int32_t mipFilter,
	int32_t addressU,
	int32_t addressV,
	int32_t addressW,
	float lodMin,
	float lodMax,
	int32_t maxAnisotropy,
	int32_t compare,
	const char *label);
void mtlReleaseSampler(MtlSampler sampler);

MtlLibrary mtlNewLibrary(MtlDevice device, const char *source, int strictMath);
int32_t mtlTakesBytecode(void);
MtlLibrary mtlNewLibraryFromBytes(MtlDevice device, const uint8_t *bytes, int64_t size);
MtlFunction mtlNewFunction(MtlLibrary library, const char *entryPoint);
const char *mtlErrorLog(void);
void mtlReleaseLibrary(MtlLibrary library);
void mtlReleaseFunction(MtlFunction shaderFunction);

void mtlPipelineReset(void);
void mtlPipelineLabel(const char *label);
void mtlPipelineAttribute(int32_t location, int32_t format, int32_t offset, int32_t bufferIndex);
void mtlPipelineLayout(int32_t bufferIndex, int32_t stride, int32_t perInstance);
void mtlPipelineColor(
	int32_t index,
	int32_t pixelFormat,
	int32_t blendEnabled,
	int32_t sourceColor,
	int32_t destinationColor,
	int32_t operationColor,
	int32_t sourceAlpha,
	int32_t destinationAlpha,
	int32_t operationAlpha,
	int32_t writeMask);
MtlPipeline mtlNewPipeline(
	MtlDevice device,
	MtlFunction vertex,
	MtlFunction fragment,
	int32_t depthFormat,
	int32_t stencilFormat,
	int32_t sampleCount);
// Compiles what mtlNewPipeline(the same) would make on a thread of Metal's. mtlPipelineAsked answers 1 from then on for `ticket`,
// which counts up from 1, and mtlTakePipeline gives the pipeline, or NULL where it failed or is no longer kept.
void mtlAskPipeline(
	MtlDevice device,
	MtlFunction vertex,
	MtlFunction fragment,
	int32_t depthFormat,
	int32_t stencilFormat,
	int32_t sampleCount,
	int32_t ticket);
int32_t mtlPipelineAsked(int32_t ticket);
int32_t mtlPipelineKept(int32_t ticket);
MtlPipeline mtlTakePipeline(int32_t ticket);
// Before the device goes: releases what nobody took, and keeps nothing of the first `issued` tickets that ends later.
void mtlGiveUpPipelines(int32_t issued);
void mtlReleasePipeline(MtlPipeline pipeline);
MtlDepthState mtlNewDepthState(
	MtlDevice device,
	int32_t compare,
	int32_t depthWrite,
	int32_t stencil,
	uint32_t readMask,
	uint32_t writeMask,
	int32_t frontFail,
	int32_t frontDepthFail,
	int32_t frontPass,
	int32_t frontCompare,
	int32_t backFail,
	int32_t backDepthFail,
	int32_t backPass,
	int32_t backCompare);
void mtlReleaseDepthState(MtlDepthState state);

void mtlPassReset(void);
void mtlPassColor(
	int32_t index,
	MtlTexture texture,
	int32_t level,
	int32_t slice,
	int32_t depthPlane,
	MtlTexture resolve,
	int32_t resolveLevel,
	int32_t resolveSlice,
	int32_t loadAction,
	int32_t storeAction,
	double r,
	double g,
	double b,
	double a);
void mtlPassDepth(MtlTexture texture, int32_t level, int32_t slice, int32_t loadAction, int32_t storeAction, double depth, int32_t stencil, int32_t stencilLoadAction, int32_t stencilStoreAction, uint32_t stencilClear);
MtlEncoder mtlBeginPass(MtlCommandBuffer commandBuffer);
void mtlEndPass(MtlEncoder encoder);

void mtlSetDrawable(void *drawable);
void mtlPresentDrawable(MtlCommandBuffer commandBuffer);

void mtlSetViewport(MtlEncoder encoder, double x, double y, double width, double height, double near, double far);
void mtlSetBlendColor(MtlEncoder encoder, double r, double g, double b, double a);
void mtlSetScissorRect(MtlEncoder encoder, int32_t x, int32_t y, int32_t width, int32_t height);
void mtlSetPipeline(
	MtlEncoder encoder,
	MtlPipeline pipeline,
	MtlDepthState depth,
	int32_t cullMode,
	int32_t winding,
	float depthBias,
	float depthBiasSlope,
	float depthBiasClamp,
	int32_t depthClamp,
	int32_t wireframe);
void mtlSetStencilReference(MtlEncoder encoder, uint32_t reference);
void mtlSetVertexBuffer(MtlEncoder encoder, MtlBuffer buffer, int64_t offset, int32_t index);
void mtlSetFragmentBuffer(MtlEncoder encoder, MtlBuffer buffer, int64_t offset, int32_t index);
void mtlSetVertexBytes(MtlEncoder encoder, const uint32_t *bytes, int64_t length, int32_t index);
void mtlSetFragmentBytes(MtlEncoder encoder, const uint32_t *bytes, int64_t length, int32_t index);
void mtlSetVertexBufferOffset(MtlEncoder encoder, int64_t offset, int32_t index);
void mtlSetFragmentBufferOffset(MtlEncoder encoder, int64_t offset, int32_t index);
void mtlSetVertexTexture(MtlEncoder encoder, MtlTexture texture, int32_t index);
void mtlSetFragmentTexture(MtlEncoder encoder, MtlTexture texture, int32_t index);
void mtlSetVertexSampler(MtlEncoder encoder, MtlSampler sampler, int32_t index);
void mtlSetFragmentSampler(MtlEncoder encoder, MtlSampler sampler, int32_t index);
void mtlDraw(MtlEncoder encoder, int32_t primitive, int32_t vertexCount, int32_t instanceCount, int32_t firstVertex, int32_t firstInstance);
void mtlDrawIndexed(
	MtlEncoder encoder,
	int32_t primitive,
	MtlBuffer indexBuffer,
	int32_t indexType,
	int64_t indexOffset,
	int32_t indexCount,
	int32_t instanceCount,
	int32_t baseVertex,
	int32_t firstInstance);
void mtlDrawIndexedIndirect(
	MtlEncoder encoder,
	int32_t primitive,
	MtlBuffer indexBuffer,
	int32_t indexType,
	int64_t indexOffset,
	MtlBuffer records,
	int64_t recordOffset);

void mtlSetLabel(void *object, const char *label);
void mtlPushDebugGroup(MtlCommandBuffer commandBuffer, const char *label);
void mtlPopDebugGroup(MtlCommandBuffer commandBuffer);
void mtlEncoderPushDebugGroup(MtlEncoder encoder, const char *label);
void mtlEncoderPopDebugGroup(MtlEncoder encoder);
void mtlEncoderInsertSignpost(MtlEncoder encoder, const char *label);

int64_t mtlMaxBufferLength(MtlDevice device);
int32_t mtlMaxThreadsPerThreadgroup(MtlDevice device, int32_t axis);
int32_t mtlSupportsFloat32Filtering(MtlDevice device);
int32_t mtlSupportsRg11b10Render(MtlDevice device);
int32_t mtlSupportsIndirectBaseInstance(MtlDevice device);
int32_t mtlSupportsDepthClipControl(MtlDevice device);
int32_t mtlSupportsPolygonModeLine(MtlDevice device);
int32_t mtlSupportsBc(MtlDevice device);
int32_t mtlSupportsEtc2(MtlDevice device);
int32_t mtlSupportsAstc(MtlDevice device);
int32_t mtlSupportsTimestamps(MtlDevice device);

MtlComputePipeline mtlNewComputePipeline(MtlDevice device, MtlFunction compute, const char *label);
int32_t mtlComputeMaxThreads(MtlComputePipeline pipeline);
void mtlReleaseComputePipeline(MtlComputePipeline pipeline);
MtlEncoder mtlBeginComputePass(MtlCommandBuffer commandBuffer, const char *label);
void mtlComputeSetPipeline(MtlEncoder encoder, MtlComputePipeline pipeline);
void mtlComputeSetBuffer(MtlEncoder encoder, MtlBuffer buffer, int64_t offset, int32_t index);
void mtlComputeSetBytes(MtlEncoder encoder, const uint32_t *bytes, int64_t length, int32_t index);
void mtlComputeSetBufferOffset(MtlEncoder encoder, int64_t offset, int32_t index);
void mtlComputeSetTexture(MtlEncoder encoder, MtlTexture texture, int32_t index);
void mtlComputeSetSampler(MtlEncoder encoder, MtlSampler sampler, int32_t index);
void mtlComputeBarrier(MtlEncoder encoder);
void mtlDispatch(MtlEncoder encoder, int32_t x, int32_t y, int32_t z, int32_t threadsX, int32_t threadsY, int32_t threadsZ);
void mtlDispatchIndirect(MtlEncoder encoder, MtlBuffer arguments, int64_t offset, int32_t threadsX, int32_t threadsY, int32_t threadsZ);

MtlSampleBuffer mtlNewSampleBuffer(MtlDevice device, int32_t count, const char *label);
void mtlReleaseSampleBuffer(MtlSampleBuffer samples);
void mtlResolveCounters(MtlCommandBuffer commandBuffer, MtlSampleBuffer samples, int32_t first, int32_t count, MtlBuffer destination, int64_t destinationOffset);
void mtlPassSamples(MtlSampleBuffer samples, int32_t startIndex, int32_t endIndex);
void mtlPassVisibility(MtlBuffer buffer);
void mtlSetVisibility(MtlEncoder encoder, int32_t enabled, int64_t offset);

const char *mtlConstantsDisagreement(const int32_t *values, int32_t count);
