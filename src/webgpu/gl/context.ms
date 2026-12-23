import { GPU_MAX_VERTEX_ATTRIBUTES } from "../types.ms";
import { extensionOn } from "./calls";
import {
	GL_MAJOR_VERSION,
	GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS,
	GL_MAX_FRAGMENT_SHADER_STORAGE_BLOCKS,
	GL_MAX_IMAGE_UNITS,
	GL_MAX_SHADER_STORAGE_BUFFER_BINDINGS,
	GL_MAX_VERTEX_ATTRIBS,
	GL_MAX_VERTEX_SHADER_STORAGE_BLOCKS,
	GL_MINOR_VERSION,
	OGL_CAPABILITY_COMPUTE,
	OGL_CAPABILITY_DEBUG,
	OGL_CAPABILITY_EXACT_SAMPLES,
	OGL_CAPABILITY_TIMER,
} from "./constants";
import { COMPUTE_CONTEXT_VERSION, DEBUG_CONTEXT_VERSION, checkContext } from "./profile";
import { stop } from "./stop";
import { oglCapabilities, oglGetInteger, oglQueryCounterBits } from "./glCalls";

export const MAX_TEXTURE_UNITS = 16;

export let contextVersion: int32 = 0;
export let computeSupported = false;
export let debugSupported = false;
export let timerSupported = false;
export let exactSamples = false;
export let compilesInParallel = false;
export let maxStorageBindings: int32 = 0;
export let vertexStorageBlocks: int32 = 0;
export let fragmentStorageBlocks: int32 = 0;
export let maxImageUnits: int32 = 0;
export let maxVertexAttributes: int32 = 0;
export let maxTextureUnits: int32 = 0;

export function readContext(): void {
	contextVersion = oglGetInteger(GL_MAJOR_VERSION) * 100 + oglGetInteger(GL_MINOR_VERSION) * 10;
	checkContext(contextVersion);
	maxVertexAttributes = Math.min(oglGetInteger(GL_MAX_VERTEX_ATTRIBS), GPU_MAX_VERTEX_ATTRIBUTES);
	maxTextureUnits = Math.min(
		oglGetInteger(GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS),
		MAX_TEXTURE_UNITS,
	);
	const capabilities = oglCapabilities();
	computeSupported = (capabilities & OGL_CAPABILITY_COMPUTE) != 0 &&
		contextVersion >= COMPUTE_CONTEXT_VERSION;
	debugSupported = (capabilities & OGL_CAPABILITY_DEBUG) != 0 &&
		contextVersion >= DEBUG_CONTEXT_VERSION;
	timerSupported = (capabilities & OGL_CAPABILITY_TIMER) != 0 && oglQueryCounterBits() > 0;
	exactSamples = (capabilities & OGL_CAPABILITY_EXACT_SAMPLES) != 0;
	compilesInParallel = extensionOn("KHR_parallel_shader_compile") ||
		extensionOn("ARB_parallel_shader_compile");
	if (computeSupported) {
		maxStorageBindings = oglGetInteger(GL_MAX_SHADER_STORAGE_BUFFER_BINDINGS);
		maxImageUnits = oglGetInteger(GL_MAX_IMAGE_UNITS);
	}
	vertexStorageBlocks = computeSupported ? oglGetInteger(GL_MAX_VERTEX_SHADER_STORAGE_BLOCKS) : 0;
	fragmentStorageBlocks = computeSupported
		? oglGetInteger(GL_MAX_FRAGMENT_SHADER_STORAGE_BLOCKS)
		: 0;
}

@noinline export function stopOnNoCompute(what: string): void {
	if (computeSupported) { return; }
	when (webgl2) {
		stop(
			`${what} is not available on WebGL2: it has no compute shaders or shader storage ` +
				"buffers (GL 4.3 or GLES 3.1 required)",
		);
	} else {
		stop(
			`${what} needs compute shaders and shader storage buffers, absent from context ` +
				`version ${contextVersion} (GL 4.3 or GLES 3.1 required)`,
		);
	}
}
