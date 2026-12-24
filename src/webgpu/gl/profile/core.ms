import { GPUBackend, featureBit } from "../../types.ms";
import { BlendState, sameFactors, sameOperations } from "../blend";
import { bound } from "../bound";
import { extensionOn, setCapability } from "../calls";
import {
	GL_BLEND,
	GL_CONTEXT_FLAGS,
	GL_CONTEXT_FLAG_ROBUST_ACCESS_BIT,
	GL_DEPTH_CLAMP,
	GL_FILL,
	GL_FRAMEBUFFER_SRGB,
	GL_LINE,
	GL_MULTISAMPLE,
	GL_PRIMITIVE_RESTART_FIXED_INDEX,
	GL_PROGRAM_POINT_SIZE,
	GL_TEXTURE_2D_MULTISAMPLE,
	GL_TEXTURE_CUBE_MAP_SEAMLESS,
} from "../constants";
import { FormatInfo } from "../conv";
import { stop } from "../stop";
import {
	oglBindTexture,
	oglBlendEquationSeparatei,
	oglBlendFuncSeparatei,
	oglColorMaski,
	oglDisable,
	oglDisablei,
	oglDrawArraysInstancedBaseInstance,
	oglDrawElementsBaseVertex,
	oglDrawElementsInstancedBaseVertex,
	oglDrawElementsInstancedBaseVertexBaseInstance,
	oglEnable,
	oglEnablei,
	oglGetInteger,
	oglMultiDrawElementsIndirectUncached,
	oglPolygonMode,
	oglSamplerBorderColor,
	oglTexStorage2DMultisample,
} from "../glCalls";

export const PROFILE: GPUBackend = "glcore";
export const COMPUTE_CONTEXT_VERSION = 430;
export const DEBUG_CONTEXT_VERSION = 430;

export function contextNameOf(version: int32): string { return `GL context version ${version}`; }

export function checkContext(version: int32): void {
	if (version < 430) { stop(`the current context is GL ${version}; the GL backend needs 430`); }
	if ((oglGetInteger(GL_CONTEXT_FLAGS) & GL_CONTEXT_FLAG_ROBUST_ACCESS_BIT) == 0) {
		stop(
			"the current GL context lacks robust buffer access; create it with the robust access " +
				"flag",
		);
	}
}

export function multisampleTarget(): int32 { return GL_TEXTURE_2D_MULTISAMPLE; }

// RGTC is core in GL 3.0 and BPTC in 4.2.
export function profileFeatureBits(): uint32 {
	let bits = featureBit("float32-filterable") | featureBit("float32-blendable") |
		featureBit("rg11b10ufloat-renderable") | featureBit("depth-clip-control") |
		featureBit("polygon-mode-line");
	if (extensionOn("EXT_texture_compression_s3tc")) {
		bits |= featureBit("texture-compression-bc");
	}
	if (extensionOn("KHR_texture_compression_astc_ldr")) {
		bits |= featureBit("texture-compression-astc");
	}
	return bits;
}

@inline export function readFloatTargets(version: int32): void {}

@inline export function lacksColorBufferFloat(info: FormatInfo): boolean { return false; }

export function resetDesktopState(): void {
	oglEnable(GL_MULTISAMPLE);
	oglEnable(GL_PROGRAM_POINT_SIZE);
	oglDisable(GL_DEPTH_CLAMP);
	oglPolygonMode(GL_FILL);
}

@inline export function checkUnclippedDepth(on: boolean): void {}

export function setDepthClamp(on: boolean): void { setCapability(GL_DEPTH_CLAMP, on); }

export function setPrimitiveRestart(on: boolean): void {
	setCapability(GL_PRIMITIVE_RESTART_FIXED_INDEX, on);
}

export function setPolygonLine(on: boolean): void { oglPolygonMode(on ? GL_LINE : GL_FILL); }

export function enableSeamlessCubemaps(): void { oglEnable(GL_TEXTURE_CUBE_MAP_SEAMLESS); }

export function unbindMultisampleTexture(): void { oglBindTexture(GL_TEXTURE_2D_MULTISAMPLE, 0); }

export function storeMultisampleTexture(
	target: int32,
	sampleCount: int32,
	internalFormat: int32,
	width: int32,
	height: int32,
): void {
	oglTexStorage2DMultisample(target, sampleCount, internalFormat, width, height);
}

export function setMultisample(sampleCount: int32): void {
	setCapability(GL_MULTISAMPLE, sampleCount > 1);
}

export function setFramebufferSrgb(on: boolean): void { setCapability(GL_FRAMEBUFFER_SRGB, on); }

export function setSamplerBorderColor(native: uint32): void {
	oglSamplerBorderColor(native, 0, 0, 0, 1);
}

@inline export function checkTargetsAlike(
	target: int32,
	first: int32,
	sameMask: boolean,
	sameBlending: boolean,
): void {
}

@inline export function checkDepthReadback(info: FormatInfo): void {}

@inline export function shiftVertexFetch(baseVertex: int32, firstInstance: int32): void {}

export function drawArraysBaseInstance(
	mode: int32,
	firstVertex: int32,
	vertexCount: int32,
	instanceCount: int32,
	firstInstance: int32,
): void {
	oglDrawArraysInstancedBaseInstance(
		mode,
		firstVertex,
		vertexCount,
		instanceCount,
		firstInstance,
	);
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
		if (firstInstance == 0) {
			oglDrawElementsInstancedBaseVertex(
				mode,
				indexCount,
				indexType,
				offset,
				instanceCount,
				baseVertex,
			);
		} else {
			oglDrawElementsInstancedBaseVertexBaseInstance(
				mode,
				indexCount,
				indexType,
				offset,
				instanceCount,
				baseVertex,
				firstInstance,
			);
		}
	} else {
		oglDrawElementsBaseVertex(mode, indexCount, indexType, offset, baseVertex);
	}
}

export function indirectFeatureBits(): uint32 { return featureBit("indirect-first-instance"); }

export function multiDrawElementsIndirect(
	mode: int32,
	indexType: int32,
	buffer: uint32,
	offset: int64,
	drawCount: int32,
): void {
	oglMultiDrawElementsIndirectUncached(mode, indexType, buffer, offset, drawCount);
}

export function applyBlend(i: int32, next: BlendState, current: BlendState): void {
	if (next.enabled != current.enabled) {
		if (next.enabled) { oglEnablei(GL_BLEND, i); } else { oglDisablei(GL_BLEND, i); }
	}
	if (!next.sameFactors(current)) {
		oglBlendFuncSeparatei(
			i,
			next.sourceColor,
			next.destinationColor,
			next.sourceAlpha,
			next.destinationAlpha,
		);
	}
	if (!next.sameOperations(current)) {
		oglBlendEquationSeparatei(i, next.operationColor, next.operationAlpha);
	}
}

export function applyWriteMask(i: int32, mask: int32): void { oglColorMaski(i, mask); }
