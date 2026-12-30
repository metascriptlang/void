import "../host/gpu";
import { doorOriginTopLeft } from "./doorGpu/device";
import { doorMakeDataImage, doorUpdateDataFloats, doorUpdateDataWords } from "./doorGpu/dataImages";
import { doorFormatRenderable } from "./doorGpu/deviceFormats";
import { doorImageAlive } from "./doorGpu/images";
import { doorMakeArrayImage, doorMakeVolumeImage } from "./doorGpu/layeredImages";
import { doorLayoutPerInstance } from "./doorGpu/layouts";
import { PassState, doorPassState } from "./doorGpu/openPass";
import { PixelFormat } from "./doorGpu/pixelFormat";
import { doorMakeComparisonSampler, doorMakeSampler } from "./doorGpu/samplers";
import { DOOR_MAX_COLOR_ATTACHMENTS, DOOR_UNIFORM_SLOTS } from "./doorGpu/slots";
import {
	doorMakeArrayTargetImage,
	doorMakeCubeTargetImage,
	doorMakeTargetImage,
} from "./doorGpu/targetImages";
import { doorViewAlive } from "./doorGpu/views";
import { FilterMode, Wrap } from "./state";

@include("../host/bridge.h");
extern function voidLoseContext(): void;

export { PixelFormat } from "./doorGpu/pixelFormat";
export { PassState, doorPassAttachesView as passAttachesView } from "./doorGpu/openPass";
export {
	LoadAction,
	StoreAction,
	doorBeginPass as beginPassWith,
	doorEndPass as endPass,
	doorScreenHasDepth as screenHasDepth,
} from "./doorGpu/passes";
export { doorBeginScreenPass as beginScreenPassWith, doorCommit as commit } from "./doorGpu.ms";
export {
	doorDestroyShader as destroyShader,
	doorMakeShader as makeShader,
	doorProgramCount as programCount,
	doorProgramLayout as programLayout,
	doorSamplerSlotMask as samplerSlotMask,
	doorStorageSlotMask as storageSlotMask,
	doorTextureSlotMask as textureSlotMask,
	doorUniformBlockBytes as uniformBlockBytes,
	doorUniformSlotMask as uniformSlotMask,
} from "./doorGpu/programs";
export { doorLayoutFloats as layoutFloats } from "./doorGpu/layouts";
export {
	doorAskPipeline as askPipeline,
	doorMakePipeline as makePipeline,
	doorPipelineWaits as pipelineWaits,
	doorStartAskedPipelines as startAskedPipelines,
} from "./doorGpu/makePipeline";
export { doorDestroyPipeline as destroyPipeline } from "./doorGpu/pipelines";
export {
	doorMakeBlockImage as makeBlockImage,
	doorMakeHalfImage as makeHalfImage,
	doorMakeImage as makeImage,
	doorMakeImageMips as makeImageMips,
} from "./doorGpu/uploadedImages";
export { doorMakeCubeImage as makeCubeImage } from "./doorGpu/layeredImages";
export { doorDestroyImage as destroyImage } from "./doorGpu/images";
export {
	doorDestroyView as destroyView,
	doorMakeArrayAttachmentView as makeArrayAttachmentView,
	doorMakeCubeAttachmentView as makeCubeAttachmentView,
	doorMakeLevelView as makeLevelView,
	doorMakeTextureView as makeTextureView,
} from "./doorGpu/views";
export {
	doorDestroySampler as destroySampler,
	doorMakeSamplerEx as makeSamplerEx,
	doorSamplerAlive as samplerAlive,
} from "./doorGpu/samplers";
export {
	doorEnvironmentColorFormat as environmentColorFormat,
	doorEnvironmentDepthFormat as environmentDepthFormat,
	doorEnvironmentSampleCount as environmentSampleCount,
} from "./doorGpu/deviceFormats";
export {
	doorContextGeneration as contextGeneration,
	doorFrameIndex as frameIndex,
} from "./doorGpu/device";
export {
	doorLiveBuffers as liveBuffers,
	doorLiveImages as liveImages,
	doorLivePipelines as livePipelines,
	doorLiveSamplers as liveSamplers,
	doorLiveShaders as liveShaders,
	doorLiveViews as liveViews,
} from "./doorGpu/resident";
import { ImageId, ImageViewId, SamplerId } from "./handles";

when (emcc && !voidDummy && !voidCpu) {
	export { doorMakeExternalImage as makeExternalImage } from "./doorGpu/uploadedImages";
}

export const UNIFORM_SLOTS: int32 = DOOR_UNIFORM_SLOTS;
export const MAX_COLOR_ATTACHMENTS: int32 = DOOR_MAX_COLOR_ATTACHMENTS;

export function layoutPerInstance(layout: int32, buffer: int32): boolean {
	return doorLayoutPerInstance(layout, buffer) != 0;
}

export function makeTargetImage(
	width: int32, height: int32, format: PixelFormat, levels: int32 = 1,
): ImageId {
	return doorMakeTargetImage(width, height, format as int32, levels);
}

export function makeCubeTargetImage(size: int32, levels: int32, format: PixelFormat): ImageId {
	return doorMakeCubeTargetImage(size, levels, format as int32);
}

export function makeArrayTargetImage(size: int32, layers: int32, format: PixelFormat): ImageId {
	return doorMakeArrayTargetImage(size, layers, format as int32);
}

export function makeArrayImage<T>(
	width: int32, height: int32, layers: int32, format: PixelFormat, data: Readonly<Span<T>>,
): ImageId {
	return doorMakeArrayImage(width, height, layers, format as int32, data);
}

export function makeVolumeImage<T>(
	width: int32, height: int32, depth: int32, format: PixelFormat, data: Readonly<Span<T>>,
): ImageId {
	return doorMakeVolumeImage(width, height, depth, format as int32, data);
}

export function makeDataImage(width: int32, height: int32, format: PixelFormat): ImageId {
	return doorMakeDataImage(width, height, format as int32);
}

export function updateDataFloats(image: ImageId, data: Readonly<Span<float32>>): boolean {
	return doorUpdateDataFloats(image, data) != 0;
}

export function updateDataWords(image: ImageId, data: Readonly<Span<uint32>>): boolean {
	return doorUpdateDataWords(image, data) != 0;
}

export function makeSampler(filter: FilterMode, wrap: Wrap): SamplerId {
	return doorMakeSampler(filter as int32, wrap as int32);
}

export function makeComparisonSampler(filter: FilterMode, wrap: Wrap): SamplerId {
	return doorMakeComparisonSampler(filter as int32, wrap as int32);
}

export function imageAlive(image: ImageId): boolean { return doorImageAlive(image) != 0; }
export function viewAlive(view: ImageViewId): boolean { return doorViewAlive(view) != 0; }

export function passState(): PassState { return doorPassState() as PassState; }

// Framebuffer and texture rows start at the top (D3D11, Metal) rather than the bottom (GL).
export function originTopLeft(): boolean { return doorOriginTopLeft() != 0; }

// Whether this device can draw into a target of this format; Rgba16f needs a color-buffer-float
// extension on GLES3 and WebGL2 (sokol_gfx.h _sg_gl_init_pixelformats_half_float).
export function formatRenderable(format: PixelFormat): boolean {
	return doorFormatRenderable(format as int32);
}

export function loseContext(): void { voidLoseContext(); }
