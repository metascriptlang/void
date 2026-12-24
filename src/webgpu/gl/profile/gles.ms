import { GPUBackend, featureBit } from "../../types.ms";
import { BlendState, sameFactors, sameOperations } from "../blend";
import { bound } from "../bound";
import { extensionOn, setCapability } from "../calls";
import { GL_BLEND, GL_PRIMITIVE_RESTART_FIXED_INDEX, GL_RENDERBUFFER } from "../constants";
import { FormatInfo } from "../conv";
import { stop } from "../stop";
import {
	oglBlendEquationSeparate,
	oglBlendFuncSeparate,
	oglColorMask,
	oglDrawArraysInstanced,
	oglDrawElements,
	oglDrawElementsInstanced,
	oglHasExtension,
} from "../glCalls";

export const PROFILE: GPUBackend = "gles3";
export const COMPUTE_CONTEXT_VERSION = 310;
export const DEBUG_CONTEXT_VERSION = 320;

export function contextNameOf(version: int32): string {
	when (webgl2) { return "WebGL2"; } else { return `GLES context version ${version}`; }
}

export function checkContext(version: int32): void {
	if (version < 300) {
		stop(`the current context is GLES ${version}; the GLES3 backend needs 300`);
	}
}

export function multisampleTarget(): int32 { return GL_RENDERBUFFER; }

// Dawn PhysicalDeviceGL.cpp:204-265; ETC2 is core in ES 3.0, and WebGL2 names it an extension.
export function profileFeatureBits(): uint32 {
	let bits: uint32 = 0;
	if (oglHasExtension("OES_texture_float_linear") != 0) {
		bits |= featureBit("float32-filterable");
	}
	if (extensionOn("EXT_float_blend")) { bits |= featureBit("float32-blendable"); }
	if (drawsFloat32) { bits |= featureBit("rg11b10ufloat-renderable"); }
	if (
		(extensionOn("WEBGL_compressed_texture_s3tc") ||
			extensionOn("EXT_texture_compression_s3tc")) &&
		extensionOn("EXT_texture_compression_rgtc") &&
		extensionOn("EXT_texture_compression_bptc")
	) {
		bits |= featureBit("texture-compression-bc");
	}
	when (webgl2) {
		if (extensionOn("WEBGL_compressed_texture_etc")) {
			bits |= featureBit("texture-compression-etc2");
		}
	} else {
		bits |= featureBit("texture-compression-etc2");
	}
	if (
		extensionOn("WEBGL_compressed_texture_astc") ||
		extensionOn("KHR_texture_compression_astc_ldr")
	) {
		bits |= featureBit("texture-compression-astc");
	}
	return bits;
}

let drawsFloat32: boolean = false;
let drawsFloat16: boolean = false;

// sokol_gfx.h:10675-10705. EXT_color_buffer_float names the 16-bit formats too, and GLES 3.2 has
// them all.
export function readFloatTargets(version: int32): void {
	drawsFloat32 = version >= 320 || extensionOn("EXT_color_buffer_float");
	drawsFloat16 = drawsFloat32 || extensionOn("EXT_color_buffer_half_float");
}

export function lacksColorBufferFloat(info: FormatInfo): boolean {
	return info.floatBits == 32 && !drawsFloat32 || info.floatBits == 16 && !drawsFloat16;
}

@inline export function resetDesktopState(): void {}

export function checkUnclippedDepth(on: boolean): void {
	if (on) { stop("primitive.unclippedDepth needs GL_DEPTH_CLAMP, which GLES3 and WebGL2 lack"); }
}

@inline export function setDepthClamp(on: boolean): void {}

// WebGL2 always restarts a strip at the all-ones index and refuses the capability's enum.
export function setPrimitiveRestart(on: boolean): void {
	when (!webgl2) { setCapability(GL_PRIMITIVE_RESTART_FIXED_INDEX, on); }
}

export function setPolygonLine(on: boolean): void {
	if (on) {
		stop("primitive.polygonMode 'line' needs glPolygonMode, which GLES3 and WebGL2 lack");
	}
}

@inline export function enableSeamlessCubemaps(): void {}

@inline export function unbindMultisampleTexture(): void {}

@inline export function storeMultisampleTexture(
	target: int32,
	sampleCount: int32,
	internalFormat: int32,
	width: int32,
	height: int32,
): void {
}

@inline export function setMultisample(sampleCount: int32): void {}

@inline export function setFramebufferSrgb(on: boolean): void {}

@inline export function setSamplerBorderColor(native: uint32): void {}

export function checkTargetsAlike(
	target: int32,
	first: int32,
	sameMask: boolean,
	sameBlending: boolean,
): void {
	if (!sameMask) {
		stop(
			`fragment.targets[${target}].writeMask differs from target ${first}; GLES3 masks ` +
				"every target alike",
		);
	}
	if (!sameBlending) {
		stop(
			`fragment.targets[${target}].blend differs from target ${first}; GLES3 blends every ` +
				"target alike",
		);
	}
}

export function checkDepthReadback(info: FormatInfo): void {
	if (info.depth) {
		stop(
			"copyTextureToBuffer of a depth GPUTexture: GLES has no glReadPixels of " +
				"GL_DEPTH_COMPONENT",
		);
	}
}

// GLES3 has no base vertex or base instance draw, so the attribute pointers start that many
// elements in instead (Dawn CommandBufferGL.cpp VertexStateBufferBindingTracker::Apply).
export function shiftVertexFetch(baseVertex: int32, firstInstance: int32): void {
	if (baseVertex == bound.baseVertex && firstInstance == bound.firstInstance) { return; }
	bound.baseVertex = baseVertex;
	bound.firstInstance = firstInstance;
	bound.vertexDirty = true;
}

export function drawArraysBaseInstance(
	mode: int32,
	firstVertex: int32,
	vertexCount: int32,
	instanceCount: int32,
	firstInstance: int32,
): void {
	oglDrawArraysInstanced(mode, firstVertex, vertexCount, instanceCount);
}

export function drawElementsBaseVertex(
	mode: int32,
	indexCount: int32,
	indexType: int32,
	offset: int64,
	instanceCount: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	if (instanceCount > 1 || bound.instanced) {
		oglDrawElementsInstanced(mode, indexCount, indexType, offset, instanceCount);
	} else {
		oglDrawElements(mode, indexCount, indexType, offset);
	}
}

export function indirectFeatureBits(): uint32 { return 0; }

export function multiDrawElementsIndirect(
	mode: int32,
	indexType: int32,
	buffer: uint32,
	offset: int64,
	drawCount: int32,
): void {
	stop("multiDrawIndexedIndirect: a GLES indirect draw has no base instance");
}

export function applyBlend(i: int32, next: BlendState, current: BlendState): void {
	if (i != 0) { return; }
	if (next.enabled != current.enabled) { setCapability(GL_BLEND, next.enabled); }
	if (!next.sameFactors(current)) {
		oglBlendFuncSeparate(
			next.sourceColor,
			next.destinationColor,
			next.sourceAlpha,
			next.destinationAlpha,
		);
	}
	if (!next.sameOperations(current)) {
		oglBlendEquationSeparate(next.operationColor, next.operationAlpha);
	}
}

export function applyWriteMask(i: int32, mask: int32): void {
	if (i == 0) { oglColorMask(mask); }
}
