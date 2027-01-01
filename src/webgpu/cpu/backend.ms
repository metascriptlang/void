export {
	BACKEND,
	adapterInfo,
	beginUse,
	endUse,
	features,
	formatRenderable,
	limits,
	setup,
	shutdown,
} from "./adapter";
export {
	createBuffer,
	destroyBuffer,
	getMappedRange,
	mapAsync,
	writeBuffer,
	writeMappedRange,
} from "../dummy/buffer";
export { createTexture, createView, destroyTexture, destroyView, writeTexture } from "./texture";
export { createSampler, destroySampler } from "./sampler";
export { createShaderModule, destroyShaderModule } from "./shader";
export {
	askRenderPipeline,
	askedPipelinesFinished,
	createComputePipeline,
	finishAskedPipelines,
	holdAskedPipelines,
	pipelineUnclippedDepth,
	pipelineWireframe,
	renderPipelineWaits,
	startAskedPipelines,
} from "../dummy/pipeline";
export { createRenderPipeline, destroyRenderPipeline } from "./pipeline";
export { createBindGroup, destroyBindGroup } from "../dummy/bindGroup";
export { createQuerySet, destroyQuerySet, resolveQuerySet } from "../dummy/query";
export { createCommandEncoder, finish, submit } from "../dummy/queue";
export {
	beginComputePass,
	beginOcclusionQuery,
	endComputePass,
	endOcclusionQuery,
	insertDebugMarker,
	popDebugGroup,
	pushDebugGroup,
	setBindGroup,
	setComputeBindGroup,
	setComputePipeline,
	setIndexBuffer,
	setPipeline,
	setVertexBuffer,
} from "../dummy/pass";
export {
	beginRenderPass,
	dispatchWorkgroups,
	dispatchWorkgroupsIndirect,
	draw,
	drawIndexed,
	endPass,
	multiDrawIndexedIndirect,
} from "./pass";
export { setBlendConstant } from "./blend";
export { setStencilReference } from "./depth";
export { setScissorRect, setViewport } from "./raster";
export {
	copyBufferToBuffer,
	copyBufferToTexture,
	copyTextureToBuffer,
	copyTextureToTexture,
} from "./copy";
export { acquireSwapchain, adoptSwapchain } from "./surface";
export { NativeEnvironment, NativeSwapchain } from "../types/nativeHandles.ms";
