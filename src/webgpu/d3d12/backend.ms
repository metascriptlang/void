export {
	BACKEND,
	NativeEnvironment,
	adapterDescription,
	adapterInfo,
	beginUse,
	endUse,
	setup,
	shutdown,
} from "./backend/adapter.ms";
export { features, formatRenderable, limits } from "./backend/capabilities.ms";
export { removedReason } from "./backend/device.ms";
export {
	bufferHeapCount,
	descriptorStats,
	drainDebugMessages,
	executedAllocator,
	frameAllocator,
	idleSerial,
	retiredCount,
	submitFailed,
	textureHeapCount,
} from "./backend/diagnostics.ms";
export { adoptSwapchain } from "./backend/canvas.ms";
export {
	NativeSwapchain,
	acquireSwapchain,
	closeSurface,
	fitSurface,
	openSurface,
	presentSurface,
	surfaceHeight,
	surfaceNative,
	surfaceWaitable,
	surfaceWidth,
} from "./backend/surface.ms";
export {
	createBuffer,
	destroyBuffer,
	getMappedRange,
	mapAsync,
	writeBuffer,
	writeMappedRange,
} from "./backend/buffer.ms";
export {
	createTexture,
	createView,
	destroyTexture,
	destroyView,
	nativeTexture,
	viewDescriptor,
	writeTexture,
} from "./backend/texture.ms";
export { createSampler, destroySampler, samplerDescriptor } from "./backend/sampler.ms";
export {
	adoptPipelineLayout,
	askRenderPipeline,
	createComputePipeline,
	createRenderPipeline,
	createShaderModule,
	destroyRenderPipeline,
	destroyShaderModule,
	releasePipelineLayout,
	renderPipelineWaits,
	startAskedPipelines,
} from "./backend/pipeline.ms";
export {
	applyBindings,
	createBindGroup,
	destroyBindGroup,
	setBindGroup,
	setComputeBindGroup,
} from "./backend/bindGroup.ms";
export { createCommandEncoder, finish, submit } from "./backend/queue.ms";
export {
	beginRenderPass,
	endPass,
	setBlendConstant,
	setIndexBuffer,
	setPipeline,
	setScissorRect,
	setStencilReference,
	setVertexBuffer,
	setViewport,
} from "./backend/pass.ms";
export { draw, drawIndexed, multiDrawIndexedIndirect } from "./backend/draw.ms";
export {
	beginComputePass,
	dispatchWorkgroups,
	dispatchWorkgroupsIndirect,
	endComputePass,
	setComputePipeline,
} from "./backend/computePass.ms";
export {
	copyBufferToBuffer,
	copyBufferToTexture,
	copyTextureToBuffer,
	copyTextureToTexture,
} from "./backend/copy.ms";
export {
	beginOcclusionQuery,
	createQuerySet,
	destroyQuerySet,
	endOcclusionQuery,
	resolveQuerySet,
	timestampPeriod,
} from "./backend/query.ms";
export { insertDebugMarker, popDebugGroup, pushDebugGroup } from "./backend/debugGroup.ms";
