// The GPU door on Void's WebGPU-shaped layer (docs/GPU.md): the door's contract, kept so the
// render layers above see no change, with sokol's own mechanisms for what WebGPU leaves to the
// caller (uniform ring, bind group cache). Each concern is a module of doorGpu/; here are the calls
// that meet the window's frame, because the browser's window imports this file back.

import { GPUNativeSwapchain, getCurrentTexture } from "../webgpu/device.ms";
import {
	voidSwapchainDepthStencilView,
	voidSwapchainHeight,
	voidSwapchainRenderView,
	voidSwapchainResolveView,
	voidSwapchainSampleCount,
	voidSwapchainWidth,
} from "../platform/swapchainFrame";
import { doorSubmitFrame } from "./doorGpu/frame";
import { doorStartAskedPipelines } from "./doorGpu/makePipeline";
import { stopOnOpenPass } from "./doorGpu/openPass";
import { openScreenPass } from "./doorGpu/passes";
import { readTexture } from "./doorGpu/readback";
import { frameEnd } from "./frameCommit";

export {
	DOOR_UNIFORM_SLOTS,
	DOOR_MAX_COLOR_ATTACHMENTS,
	DOOR_VIEW_SLOTS,
	DOOR_SAMPLER_SLOTS,
	DOOR_SAMPLER_BINDING_BASE,
} from "./doorGpu/slots";
export { PixelFormat } from "./doorGpu/pixelFormat";
export {
	fullMipChain,
	mipSide,
	texelBytes,
	textureBytes,
	blockImageBytes,
} from "./doorGpu/textureBytes";
export {
	doorDevice,
	doorValid,
	doorContextGeneration,
	doorFrameIndex,
	doorBackendName,
	doorDeviceName,
	doorOriginTopLeft,
} from "./doorGpu/device";
export { doorSetup, doorSetupWith, doorShutdown } from "./doorGpu/lifecycle";
export {
	doorEnvironmentColorFormat,
	doorEnvironmentDepthFormat,
	doorEnvironmentSampleCount,
	doorFormatRenderable,
	blockFormatOn,
} from "./doorGpu/deviceFormats";
export {
	DOOR_STAT_DRAWS,
	DOOR_STAT_PIPELINES,
	DOOR_STAT_PASSES,
	DOOR_STAT_BUFFER_BYTES,
	DOOR_STAT_IMAGE_BYTES,
	DOOR_STAT_UNIFORM_APPLIES,
	DOOR_STAT_UNIFORM_RING_BYTES,
	DOOR_STAT_PIPELINE_CHANGES,
	DOOR_STAT_PER_FRAME_COUNT,
	DOOR_STAT_RESIDENT_BUFFER_BYTES,
	DOOR_STAT_RESIDENT_IMAGE_BYTES,
	DOOR_STAT_RESIDENT_TARGET_BYTES,
	DOOR_STAT_COUNT,
	doorFrameStat,
	DoorBindStats,
	doorBindStats,
} from "./doorGpu/stats";
export {
	trackBuffer,
	untrackBuffer,
	trackTexture,
	untrackTexture,
	doorLiveBuffers,
	doorLiveImages,
	doorLiveViews,
	doorLiveSamplers,
	doorLiveShaders,
	doorLivePipelines,
} from "./doorGpu/resident";
export {
	DoorLayout,
	DoorAttribute,
	doorLayout,
	doorRegisterLayouts,
	doorLayoutCount,
	doorLayoutFloats,
	doorLayoutPerInstance,
} from "./doorGpu/layouts";
export {
	DoorProgram,
	doorRegisterPrograms,
	doorRegisterReflectedPrograms,
	doorProgramCount,
	doorProgramLayout,
	doorUniformSlotMask,
	doorTextureSlotMask,
	doorSamplerSlotMask,
	doorStorageSlotMask,
	doorUniformBlockBytes,
	doorMakeShader,
	doorDestroyShader,
} from "./doorGpu/programs";
export {
	IndexType,
	TargetLayout,
	PipelineDescriptor,
	stencilTargetRefusal,
} from "./doorGpu/pipelineDescriptor";
export {
	doorAskPipeline,
	doorStartAskedPipelines,
	doorPipelineWaits,
	doorMakePipeline,
} from "./doorGpu/makePipeline";
export { doorDestroyPipeline } from "./doorGpu/pipelines";
export {
	PassState,
	DoorStorageBinding,
	openPassRefusal,
	renderCallRefusal,
	computeCallRefusal,
	doorOpenComputePass,
	doorRequireComputePass,
	doorCloseComputePass,
	doorPassState,
	doorPassAttachesView,
} from "./doorGpu/openPass";
export {
	doorUniformRingId,
	doorStageUniformsOf,
	doorUniformGroup,
	doorUniformRingsMixed,
	doorUniformGroupThisFrame,
	doorRetireUniformGroup,
	doorApplyUniformsOf,
	doorUniformStamp,
} from "./doorGpu/uniforms";
export { doorStorageGroup } from "./doorGpu/bindGroups";
export { doorApplyBindings, doorApplyStorageBindings } from "./doorGpu/bindings";
export {
	doorApplyPipeline,
	doorApplyStencilReference,
	doorStencilReference,
	doorDraw,
	doorDrawIndirect,
	doorDrawCounted,
	doorApplyScissor,
} from "./doorGpu/draws";
export {
	DOOR_BUFFER_VERTEX,
	DOOR_BUFFER_INDEX,
	DOOR_BUFFER_INDIRECT,
	DOOR_BUFFER_STORAGE,
	DOOR_BUFFER_TRANSIENT,
	doorMakeBuffer,
	doorMakeBufferOf,
	doorUpdateBufferOf,
	doorUpdateBufferRangeOf,
	doorCopyBuffer,
	doorAppendBufferOf,
	doorDestroyBuffer,
	doorBufferAlive,
	doorBufferSize,
} from "./doorGpu/buffers";
export { doorImageAlive, doorImageReadThisFrame, doorDestroyImage } from "./doorGpu/images";
export {
	doorMakeImage,
	doorMakeHalfImage,
	doorMakeImageMips,
	doorMakeBlockImage,
} from "./doorGpu/uploadedImages";
export {
	doorMakeCubeImage,
	doorMakeArrayImage,
	doorMakeVolumeImage,
} from "./doorGpu/layeredImages";
export {
	doorMakeTargetImage,
	doorMakeCubeTargetImage,
	doorMakeArrayTargetImage,
} from "./doorGpu/targetImages";
export { doorMakeDataImage, doorUpdateDataFloats, doorUpdateDataWords } from "./doorGpu/dataImages";
export {
	doorMakeTexture,
	doorUpdateTexture,
	doorUpdateTextureOf,
	doorUpdateTextureRect,
	doorTextureWidth,
	doorTextureHeight,
} from "./doorGpu/textures";
export {
	doorMakeTextureView,
	doorMakeLevelView,
	doorMakeCubeAttachmentView,
	doorMakeArrayAttachmentView,
	doorViewAlive,
	doorViewImage,
	doorDestroyView,
} from "./doorGpu/views";
export {
	doorMakeSampler,
	doorMakeComparisonSampler,
	doorMakeSamplerEx,
	doorSamplerAlive,
	doorDestroySampler,
} from "./doorGpu/samplers";
export {
	ReadState,
	TextureRead,
	doorReadTextureTexels,
	doorReadTexture,
	doorReadBuffer,
	doorStartRead,
	doorFinishRead,
} from "./doorGpu/readback";
export {
	doorEnableGpuTimer,
	doorGpuTimerState,
	doorGpuTimerFrame,
	doorGpuTimerPassCount,
	doorGpuTimerPassMs,
	doorGpuTimerPassLabel,
} from "./doorGpu/gpuTimes";
export {
	LoadAction,
	StoreAction,
	ColorAttachment,
	DepthAttachment,
	doorBeginPass,
	doorBeginColorPass,
	doorEndPass,
	doorBlankScreenPass,
	doorScreenPass,
	doorScreenHasDepth,
	doorApplyDepthRange,
} from "./doorGpu/passes";
export {
	doorLingerComputePass,
	doorTakeLingeringComputePass,
	frameEncoder,
	doorBeforeSubmit,
	doorSubmitFrame,
} from "./doorGpu/frame";

when (emcc && !voidDummy && !voidCpu) {
	export { doorMakeExternalImage } from "./doorGpu/uploadedImages";
}

function currentSwapchain(): GPUNativeSwapchain {
	return {
		width: voidSwapchainWidth(),
		height: voidSwapchainHeight(),
		sampleCount: voidSwapchainSampleCount(),
		renderView: voidSwapchainRenderView(),
		resolveView: voidSwapchainResolveView(),
		depthStencilView: voidSwapchainDepthStencilView(),
	};
}

export function doorBeginScreenPass(
	red: float32,
	green: float32,
	blue: float32,
	alpha: float32,
	clearApart: boolean = false,
): void {
	stopOnOpenPass("beginScreenPass");
	openScreenPass(currentSwapchain(), { r: red, g: green, b: blue, a: alpha }, clearApart);
}

// The screen pass's color target as of the last frame that drew it: the whole swapchain buffer.
export function doorReadScreen(out: Span<uint8>): int32 {
	return doorReadScreenRect(0, 0, voidSwapchainWidth(), voidSwapchainHeight(), out);
}

// 0 for a rectangle not wholly inside the screen, or an `out` that is not width * height * 4 bytes.
export function doorReadScreenRect(
	x: int32, y: int32, width: int32, height: int32, out: Span<uint8>,
): int32 {
	const swapchain = currentSwapchain();
	if (x < 0 || y < 0 || x > swapchain.width - width || y > swapchain.height - height) { return 0; }
	return readTexture(getCurrentTexture(swapchain), x, y, width, height, out);
}

// The frame's end as the door's contract has it: submit, then the registered hooks and the present.
export function doorCommit(): void {
	doorSubmitFrame();
	// What was asked while a job compiled, and nobody asks after.
	doorStartAskedPipelines();
	frameEnd();
}
