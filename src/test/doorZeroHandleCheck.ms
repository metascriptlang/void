import { D3D12_DEBUG_LAYER } from "./d3d12DebugLayer";
import {
	doorBufferSize,
	doorDestroyBuffer,
	doorDestroyImage,
	doorDestroyPipeline,
	doorDestroySampler,
	doorDestroyView,
	doorSetup,
	doorShutdown,
	doorTextureHeight,
	doorTextureWidth,
} from "../gpu/doorGpu.ms";
import { NO_BUFFER, NO_IMAGE, NO_PIPELINE, NO_SAMPLER, NO_VIEW } from "../gpu/handles";
when (windows && !voidDummy && !voidVulkan && !voidGlCore) {
	import { doorSetupWith } from "../gpu/doorGpu.ms";
	import { debugLayerMessages } from "./d3d12DebugLayer";
}

const RGBA8 = 2;
const NO_DEPTH = 0;

test "destroying or querying handle 0, which an exhausted make returns, does nothing" {
	when (windows && !voidDummy && !voidVulkan && !voidGlCore) {
		doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1, warp: true, debug: D3D12_DEBUG_LAYER });
	} else {
		doorSetup(null, null, RGBA8, NO_DEPTH, 1);
	}
	doorDestroyImage(NO_IMAGE);
	doorDestroyView(NO_VIEW);
	doorDestroySampler(NO_SAMPLER);
	doorDestroyBuffer(NO_BUFFER);
	doorDestroyPipeline(NO_PIPELINE);
	assert doorBufferSize(NO_BUFFER) == 0 && doorTextureWidth(NO_IMAGE) == 0 &&
		doorTextureHeight(NO_IMAGE) == 0;
	when (windows && !voidDummy && !voidVulkan && !voidGlCore) { assert debugLayerMessages() == 0; }
	doorShutdown();
}
