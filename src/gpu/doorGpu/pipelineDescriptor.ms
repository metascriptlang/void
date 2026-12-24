import {
	GPUBlendFactor,
	GPUBlendOperation,
	GPUCompareFunction,
	GPUCullMode,
	GPURenderPipelineDescriptor,
	GPUShaderModule,
	GPUStencilFaceState,
	GPUStencilOperation,
} from "../../webgpu/types.ms";
import { Feature, requireFeature } from "../feature";
import {
	Blend,
	Compare,
	Face,
	Operation,
	RenderState,
	Stencil,
	StencilFace,
	StencilOp,
	blends,
} from "../state";
import { stop } from "../stop";
import { colorTextureFormat, depthTextureFormat, doorEnvironmentDepthFormat } from "./deviceFormats";
import { layoutAt } from "./layouts";
import { PixelFormat } from "./pixelFormat";
import { DOOR_MAX_COLOR_ATTACHMENTS } from "./slots";

export enum IndexType {
	None,
	Uint16,
	Uint32,
}

export struct TargetLayout {
	color0: PixelFormat;
	color1: PixelFormat;
	color2: PixelFormat;
	color3: PixelFormat;
	depth: PixelFormat;
	sampleCount: int32;
}

export struct PipelineDescriptor {
	shader: uint32;
	layout: int32;
	state: RenderState;
	targets: TargetLayout;
	indexType: IndexType;
	// doorAskPipeline's ticket for the same description, 0 when nothing asked.
	asked: int32;
}

const CULL_MODES: GPUCullMode[3] = ["none", "back", "front"];
const COMPARE_FUNCTIONS: GPUCompareFunction[8] = [
	"always",
	"never",
	"equal",
	"not-equal",
	"greater",
	"greater-equal",
	"less",
	"less-equal",
];
// A pipeline with no stencil keeps the stencil as it is: Always, with every operation Keep.
const KEEP_STENCIL_FACE: StencilFace = {
	compare: Compare.Always,
	failOp: StencilOp.Keep,
	depthFailOp: StencilOp.Keep,
	passOp: StencilOp.Keep,
};
// StencilOp in its order.
const STENCIL_OPERATIONS: GPUStencilOperation[8] = [
	"keep",
	"zero",
	"replace",
	"invert",
	"increment-clamp",
	"decrement-clamp",
	"increment-wrap",
	"decrement-wrap",
];
const BLEND_FACTORS: GPUBlendFactor[10] = [
	"one",
	"zero",
	"src-alpha",
	"src",
	"dst-alpha",
	"dst",
	"one-minus-src-alpha",
	"one-minus-src",
	"one-minus-dst-alpha",
	"one-minus-dst",
];
const ALPHA_BLEND_FACTORS: GPUBlendFactor[10] = [
	"one",
	"zero",
	"src-alpha",
	"src-alpha",
	"dst-alpha",
	"dst-alpha",
	"one-minus-src-alpha",
	"one-minus-src-alpha",
	"one-minus-dst-alpha",
	"one-minus-dst-alpha",
];
const BLEND_OPERATIONS: GPUBlendOperation[5] = [
	"add",
	"subtract",
	"reverse-subtract",
	"min",
	"max",
];

// "" when a pipeline with or without a stencil can draw to a depth attachment of this format.
export function stencilTargetRefusal(stencil: boolean, depth: PixelFormat): string {
	if (!stencil || depth == PixelFormat.DepthStencil) { return ""; }
	return "a stencil on a " + depth.toString() + " target, which has no stencil bits; " +
		"DepthStencil does";
}

function stencilFaceOf(face: StencilFace): GPUStencilFaceState {
	return {
		compare: COMPARE_FUNCTIONS[face.compare as int32],
		failOp: STENCIL_OPERATIONS[face.failOp as int32],
		depthFailOp: STENCIL_OPERATIONS[face.depthFailOp as int32],
		passOp: STENCIL_OPERATIONS[face.passOp as int32],
	};
}

function colorFormatAt(targets: TargetLayout, index: int32): PixelFormat {
	return match (index) {
		0 => targets.color0,
		1 => targets.color1,
		2 => targets.color2,
		_ => targets.color3,
	};
}

@noinline export function pipelineDescriptorOf(description: PipelineDescriptor): GPURenderPipelineDescriptor {
	const layout = layoutAt(description.layout);
	const state = description.state;
	const srcColor = BLEND_FACTORS[state.blendSource as int32];
	const dstColor = BLEND_FACTORS[state.blendDestination as int32];
	const srcAlpha = ALPHA_BLEND_FACTORS[state.blendAlphaSource as int32];
	const dstAlpha = ALPHA_BLEND_FACTORS[state.blendAlphaDestination as int32];
	const opColor = BLEND_OPERATIONS[state.blendOperation as int32];
	const opAlpha = BLEND_OPERATIONS[state.blendAlphaOperation as int32];
	const writeMask = (state.colorMask as uint32) as int32;
	const depthFormat = description.targets.depth;
	const stencil: Stencil | null = state.stencil;
	const stencilRefusal = stencilTargetRefusal(
		stencil != null,
		depthFormat == PixelFormat.Default ? doorEnvironmentDepthFormat() : depthFormat,
	);
	if (stencilRefusal != "") { stop("makePipeline: " + stencilRefusal); }
	if (state.depthClamp) { requireFeature(Feature.DepthClipControl, "makePipeline with depthClamp"); }
	if (state.wireframe) { requireFeature(Feature.PolygonModeLine, "makePipeline with wireframe"); }
	const module: GPUShaderModule = { id: description.shader };
	let descriptor = {
		label: "makePipeline",
		vertex: { module, buffers: layout.buffers },
		primitive: {
			topology: "triangle-list",
			frontFace: "ccw",
			cullMode: CULL_MODES[state.culling as int32],
			unclippedDepth: state.depthClamp,
			polygonMode: state.wireframe ? "line" : "fill",
		},
		multisample: { count: description.targets.sampleCount },
		fragment: { module },
		asked: description.asked,
	} as GPURenderPipelineDescriptor;
	if (depthFormat != PixelFormat.None) {
		descriptor.depthStencil = {
			format: depthTextureFormat(depthFormat),
			depthWriteEnabled: state.depthWrite,
			depthCompare: COMPARE_FUNCTIONS[state.depthTest as int32],
			depthBias: state.depthBias,
			depthBiasSlopeScale: state.depthSlope,
			stencilFront: stencilFaceOf(KEEP_STENCIL_FACE),
			stencilBack: stencilFaceOf(KEEP_STENCIL_FACE),
		};
		if (stencil != null) {
			descriptor.depthStencil.stencilFront = stencilFaceOf(stencil.front);
			descriptor.depthStencil.stencilBack = stencilFaceOf(stencil.back);
			descriptor.depthStencil.stencilReadMask = stencil.readMask as uint32;
			descriptor.depthStencil.stencilWriteMask = stencil.writeMask as uint32;
		}
	}
	for (let i = 0; i < DOOR_MAX_COLOR_ATTACHMENTS; i++) {
		const format = colorFormatAt(description.targets, i);
		if (format == PixelFormat.None) { break; }
		descriptor.fragment.targets[i] = {
			format: colorTextureFormat(format),
			blendEnabled: state.blends(),
			blend: {
				color: { operation: opColor, srcFactor: srcColor, dstFactor: dstColor },
				alpha: { operation: opAlpha, srcFactor: srcAlpha, dstFactor: dstAlpha },
			},
			writeMask,
		};
	}
	return descriptor;
}


test "the state tables hold one entry per member of the enum that indexes them" {
	assert CULL_MODES.length as int32 == (Face.Front as int32) + 1;
	assert COMPARE_FUNCTIONS.length as int32 == (Compare.LessEqual as int32) + 1;
	assert BLEND_FACTORS.length as int32 == (Blend.OneMinusDestinationColor as int32) + 1;
	assert ALPHA_BLEND_FACTORS.length as int32 == BLEND_FACTORS.length as int32;
	assert BLEND_OPERATIONS.length as int32 == (Operation.Max as int32) + 1;
}
