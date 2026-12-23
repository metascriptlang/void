export { NativeEnvironment, NativeSwapchain } from "../types/nativeHandles.ms";
export {
	BACKEND,
	adapterInfo,
	beginUse,
	endUse,
	setup,
	shutdown,
} from "./backend/adapter";
export { features, formatRenderable, limits } from "./backend/capabilities";
export {
	acquireSemaphore,
	acquireSwapchain,
	adoptSwapchain,
	beginWindowFrame,
	endWindowFrame,
	imageAcquired,
	screenPassBegins,
	takeWindowFrameMs,
	turnCanvas,
	windowFrameUsed,
} from "./backend/surface";
export {
	createBuffer,
	destroyBuffer,
	getMappedRange,
	mapAsync,
	writeBuffer,
	writeMappedRange,
} from "./backend/buffer";
export {
	createTexture,
	createView,
	destroyTexture,
	destroyView,
	writeTexture,
} from "./backend/texture";
export { createSampler, destroySampler } from "./backend/sampler";
export {
	askRenderPipeline,
	createComputePipeline,
	createRenderPipeline,
	createShaderModule,
	destroyRenderPipeline,
	destroyShaderModule,
	keepQuietPipelines,
	renderPipelineWaits,
	startAskedPipelines,
} from "./backend/pipeline";
export {
	createBindGroup,
	destroyBindGroup,
	setBindGroup,
	setComputeBindGroup,
} from "./backend/bindGroup";
export {
	closedCommandBuffers,
	createCommandEncoder,
	finish,
	submit,
	submittedSerial,
} from "./backend/queue";
export {
	beginRenderPass,
	emptyPassWorked,
	endPass,
	setBlendConstant,
	setIndexBuffer,
	setPipeline,
	setScissorRect,
	setStencilReference,
	setVertexBuffer,
	setViewport,
} from "./backend/pass";
export { draw, drawIndexed, multiDrawIndexedIndirect } from "./backend/draw";
export {
	beginComputePass,
	dispatchWorkgroups,
	dispatchWorkgroupsIndirect,
	endComputePass,
	setComputePipeline,
} from "./backend/computePass";
export {
	copyBufferToBuffer,
	copyBufferToTexture,
	copyTextureToBuffer,
	copyTextureToTexture,
} from "./backend/copy";
export {
	beginOcclusionQuery,
	createQuerySet,
	destroyQuerySet,
	endOcclusionQuery,
	resolveQuerySet,
	timestampPeriod,
} from "./backend/query";
export { insertDebugMarker, popDebugGroup, pushDebugGroup } from "./backend/debugGroup";
