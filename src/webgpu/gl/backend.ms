export { NativeEnvironment, NativeSwapchain } from "../types/nativeHandles.ms";
export { BACKEND, adapterInfo, beginUse, endUse, setup, shutdown } from "./adapter";
export { features, formatRenderable, limits } from "./capabilities";
export {
	createBuffer,
	destroyBuffer,
	getMappedRange,
	mapAsync,
	writeBuffer,
	writeMappedRange,
} from "./buffer";
export { createTexture, destroyTexture, nativeTexture } from "./texture";
export { writeTexture } from "./texelWrite";
export { createView, destroyView } from "./view";
export { createSampler, destroySampler } from "./sampler";
export { createShaderModule, destroyShaderModule } from "./shader";
export {
	askRenderPipeline,
	createComputePipeline,
	createRenderPipeline,
	destroyRenderPipeline,
	renderPipelineWaits,
	startAskedPipelines,
} from "./pipeline";
export { createBindGroup, destroyBindGroup } from "./bindGroup";
export {
	beginOcclusionQuery,
	createQuerySet,
	destroyQuerySet,
	endOcclusionQuery,
	resolveQuerySet,
} from "./query";
export { createCommandEncoder, finish, submit } from "./queue";
export {
	beginRenderPass,
	endPass,
	setBindGroup,
	setBlendConstant,
	setIndexBuffer,
	setPipeline,
	setScissorRect,
	setStencilReference,
	setVertexBuffer,
	setViewport,
} from "./pass";
export { draw, drawIndexed, multiDrawIndexedIndirect } from "./draw";
export {
	beginComputePass,
	dispatchWorkgroups,
	dispatchWorkgroupsIndirect,
	endComputePass,
	setComputeBindGroup,
	setComputePipeline,
} from "./computePass";
export { insertDebugMarker, popDebugGroup, pushDebugGroup } from "./debugGroup";
export {
	copyBufferToBuffer,
	copyBufferToTexture,
	copyTextureToBuffer,
	copyTextureToTexture,
} from "./copy";
export { acquireSwapchain, adoptSwapchain } from "./surface";
export { BindStats, bindStats } from "./cache";

when (emcc) {
	export { copyExternalImageToTexture } from "./texelWrite";
}

when (webgl2 && !js) {
	export { bufferNameOf } from "./buffer";
	export { restoreAfterCapture, unpackTightly } from "./cache";
}
