export {
	GPUNativeEnvironment,
	destroy,
	features,
	frameIndex,
	getAdapterInfo,
	getCanvasConfiguration,
	isRenderable,
	limits,
	liveCounts,
	requestDevice,
} from "./device/gpuDevice";
export { GPUNativeSwapchain, getCurrentDepthTexture, getCurrentTexture } from "./device/swapchain";
export {
	createBuffer,
	destroy,
	getMappedRange,
	isAlive,
	mapAsync,
	mapState,
	size,
	unmap,
	writeMappedRange,
} from "./device/buffer";
export {
	baseMipLevel,
	createTexture,
	createView,
	destroy,
	format,
	height,
	isAlive,
	readThisFrame,
	texture,
	usage,
	width,
} from "./device/texture";
export { createSampler, destroy, isAlive } from "./device/sampler";
export { createShaderModule, destroy } from "./device/shader";
export {
	askRenderPipeline,
	createComputePipeline,
	createRenderPipeline,
	destroy,
	getBindGroupLayout,
	renderPipelineWaits,
	startAskedPipelines,
} from "./device/pipeline";
export { createBindGroup, destroy } from "./device/bindGroup";
export { createQuerySet, destroy, resolveQuerySet } from "./device/query";
export { replaceBuffer, submit, writeBuffer, writeTexture } from "./device/queue";
export {
	copyBufferToBuffer,
	copyBufferToTexture,
	copyTextureToBuffer,
	copyTextureToTexture,
	createCommandEncoder,
	finish,
	insertDebugMarker,
	popDebugGroup,
	pushDebugGroup,
} from "./device/encoder";
export {
	beginOcclusionQuery,
	beginRenderPass,
	draw,
	drawIndexed,
	drawIndexedCounted,
	drawIndexedIndirect,
	end,
	endOcclusionQuery,
	insertDebugMarker,
	multiDrawIndexedIndirect,
	popDebugGroup,
	pushDebugGroup,
	setBindGroup,
	setBlendConstant,
	setIndexBuffer,
	setPipeline,
	setScissorRect,
	setStencilReference,
	setVertexBuffer,
	setViewport,
} from "./device/renderPass";
export {
	beginComputePass,
	dispatchWorkgroups,
	dispatchWorkgroupsIndirect,
	end,
	insertDebugMarker,
	popDebugGroup,
	pushDebugGroup,
	setBindGroup,
	setPipeline,
} from "./device/computePass";
export { has } from "./types/deviceInfo.ms";

when (emcc && !voidDummy && !voidCpu) {
	export { copyExternalImageToTexture } from "./device/queue";
}
