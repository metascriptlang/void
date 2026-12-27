import { dx12ComputePipelineCreate, dx12RenderPipelineCreate } from "../d3d12.h";
import { COMPARISON_ALWAYS, compareFunction, formatInfo } from "../conv.ms";
import * as dxgi from "../dxgiFormat.ms";
import { NativeError, checkedFor, stop } from "../frame.ms";
import {
	DEFAULT_BLEND_OPERATION,
	DEFAULT_COMPARE,
	DEFAULT_CULL_MODE,
	DEFAULT_DESTINATION_FACTOR,
	DEFAULT_FRONT_FACE,
	DEFAULT_SOURCE_FACTOR,
	DEFAULT_STENCIL_OPERATION,
	DEFAULT_TOPOLOGY,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPUBlendComponent,
	GPUBlendFactor,
	GPUBlendOperation,
	GPUComputePipelineDescriptor,
	GPUCullMode,
	GPUFrontFace,
	GPUPrimitiveState,
	GPUPrimitiveTopology,
	GPURenderPipelineDescriptor,
	GPUStencilFaceState,
	GPUStencilOperation,
	GPUVertexFormat,
	labelOf,
} from "../../types.ms";
import {
	checkedComputeModule,
	checkedRenderModule,
	colorWriteBits,
	isStripTopology,
	stencil8Mask,
} from "../../validate.ms";
import { put } from "../../pool.ms";
import { ShaderNative, entryName } from "./shader.ms";

function vertexFormat(format: GPUVertexFormat): int32 {
	return match (format) {
		"uint8x2" => dxgi.R8G8_UINT,
		"uint8x4" => dxgi.R8G8B8A8_UINT,
		"sint8x2" => dxgi.R8G8_SINT,
		"sint8x4" => dxgi.R8G8B8A8_SINT,
		"unorm8x2" => dxgi.R8G8_UNORM,
		"unorm8x4" => dxgi.R8G8B8A8_UNORM,
		"snorm8x2" => dxgi.R8G8_SNORM,
		"snorm8x4" => dxgi.R8G8B8A8_SNORM,
		"uint16x2" => dxgi.R16G16_UINT,
		"uint16x4" => dxgi.R16G16B16A16_UINT,
		"sint16x2" => dxgi.R16G16_SINT,
		"sint16x4" => dxgi.R16G16B16A16_SINT,
		"unorm16x2" => dxgi.R16G16_UNORM,
		"unorm16x4" => dxgi.R16G16B16A16_UNORM,
		"snorm16x2" => dxgi.R16G16_SNORM,
		"snorm16x4" => dxgi.R16G16B16A16_SNORM,
		"float16x2" => dxgi.R16G16_FLOAT,
		"float16x4" => dxgi.R16G16B16A16_FLOAT,
		"float32" => dxgi.R32_FLOAT,
		"float32x2" => dxgi.R32G32_FLOAT,
		"float32x3" => dxgi.R32G32B32_FLOAT,
		"float32x4" => dxgi.R32G32B32A32_FLOAT,
		"uint32" => dxgi.R32_UINT,
		"uint32x2" => dxgi.R32G32_UINT,
		"uint32x3" => dxgi.R32G32B32_UINT,
		"uint32x4" => dxgi.R32G32B32A32_UINT,
		"sint32" => dxgi.R32_SINT,
		"sint32x2" => dxgi.R32G32_SINT,
		"sint32x3" => dxgi.R32G32B32_SINT,
		"sint32x4" => dxgi.R32G32B32A32_SINT,
	};
}

const BLEND_ZERO = 1;
const BLEND_ONE = 2;
const BLEND_SRC_COLOR = 3;
const BLEND_INV_SRC_COLOR = 4;
const BLEND_SRC_ALPHA = 5;
const BLEND_INV_SRC_ALPHA = 6;
const BLEND_DEST_ALPHA = 7;
const BLEND_INV_DEST_ALPHA = 8;
const BLEND_DEST_COLOR = 9;
const BLEND_INV_DEST_COLOR = 10;
const BLEND_SRC_ALPHA_SAT = 11;
const BLEND_BLEND_FACTOR = 14;
const BLEND_INV_BLEND_FACTOR = 15;

function colorFactor(factor: GPUBlendFactor): int32 {
	return match (factor) {
		"zero" => BLEND_ZERO,
		"one" => BLEND_ONE,
		"src" => BLEND_SRC_COLOR,
		"one-minus-src" => BLEND_INV_SRC_COLOR,
		"src-alpha" => BLEND_SRC_ALPHA,
		"one-minus-src-alpha" => BLEND_INV_SRC_ALPHA,
		"dst" => BLEND_DEST_COLOR,
		"one-minus-dst" => BLEND_INV_DEST_COLOR,
		"dst-alpha" => BLEND_DEST_ALPHA,
		"one-minus-dst-alpha" => BLEND_INV_DEST_ALPHA,
		"src-alpha-saturated" => BLEND_SRC_ALPHA_SAT,
		"constant" => BLEND_BLEND_FACTOR,
		"one-minus-constant" => BLEND_INV_BLEND_FACTOR,
	};
}

// D3D12 takes no colour factor in the alpha equation.
function alphaFactor(factor: GPUBlendFactor): int32 {
	return match (factor) {
		"src" => BLEND_SRC_ALPHA,
		"one-minus-src" => BLEND_INV_SRC_ALPHA,
		"dst" => BLEND_DEST_ALPHA,
		"one-minus-dst" => BLEND_INV_DEST_ALPHA,
		_ => colorFactor(factor),
	};
}

function blendOperation(operation: GPUBlendOperation): int32 {
	return match (operation) {
		"add" => 1,
		"subtract" => 2,
		"reverse-subtract" => 3,
		"min" => 4,
		"max" => 5,
	};
}

function stencilOperation(operation: GPUStencilOperation): int32 {
	return match (operation) {
		"keep" => 1,
		"zero" => 2,
		"replace" => 3,
		"invert" => 6,
		"increment-clamp" => 4,
		"decrement-clamp" => 5,
		"increment-wrap" => 7,
		"decrement-wrap" => 8,
	};
}

function topologyType(topology: GPUPrimitiveTopology): int32 {
	return match (topology) {
		"point-list" => 1,
		"line-list" | "line-strip" => 2,
		"triangle-list" | "triangle-strip" => 3,
	};
}

function primitiveTopology(topology: GPUPrimitiveTopology): int32 {
	return match (topology) {
		"point-list" => 1,
		"line-list" => 2,
		"line-strip" => 3,
		"triangle-list" => 4,
		"triangle-strip" => 5,
	};
}

const CULL_NONE = 1;
const CULL_FRONT = 2;
const CULL_BACK = 3;
const STRIP_CUT_DISABLED = 0;
const STRIP_CUT_16 = 1;
const STRIP_CUT_32 = 2;

const INPUT_ELEMENT_WORDS: int32 = 5;
const TARGET_WORDS: int32 = 10;
const PIPELINE_TOPOLOGY_TYPE: int32 = 0;
const PIPELINE_SAMPLE_COUNT: int32 = 1;
const PIPELINE_CULL: int32 = 2;
const PIPELINE_FRONT_CCW: int32 = 3;
const PIPELINE_DEPTH_BIAS: int32 = 4;
const PIPELINE_DSV_FORMAT: int32 = 5;
const PIPELINE_DEPTH_ENABLE: int32 = 6;
const PIPELINE_DEPTH_WRITE: int32 = 7;
const PIPELINE_DEPTH_FUNC: int32 = 8;
const PIPELINE_STENCIL_ENABLE: int32 = 9;
const PIPELINE_STENCIL_READ_MASK: int32 = 10;
const PIPELINE_STENCIL_WRITE_MASK: int32 = 11;
const PIPELINE_FRONT_FACE: int32 = 12;
const PIPELINE_BACK_FACE: int32 = 16;
const PIPELINE_STRIP_CUT: int32 = 20;
const PIPELINE_DEPTH_CLAMP: int32 = 21;
const PIPELINE_WIREFRAME: int32 = 22;
const PIPELINE_WORDS: int32 = 23;

export struct PipelineNative {
	state: uint64;
	topology: int32;
	strides: int32[GPU_MAX_VERTEX_BUFFERS];
}

export const NO_PIPELINE: PipelineNative = { state: 0, topology: 0 };

// What a pipeline is made of beside its root signature and its stages' bytes.
export struct RenderWords {
	elements: int32[INPUT_ELEMENT_WORDS * GPU_MAX_VERTEX_ATTRIBUTES];
	elementCount: int32;
	targets: int32[TARGET_WORDS * GPU_MAX_COLOR_ATTACHMENTS];
	targetCount: int32;
	state: int32[PIPELINE_WORDS];
	depthBiasSlope: float64;
	depthBiasClamp: float64;
}

@noinline function stopOnMember(member: string, value: string): never {
	stop(`${member} '${value}' is not supported`);
}

function cullMode(cull: GPUCullMode): int32 {
	return match (cull) {
		"none" => CULL_NONE,
		"front" => CULL_FRONT,
		"back" => CULL_BACK,
	};
}

function frontCounterClockwise(face: GPUFrontFace): int32 {
	return match (face) {
		"ccw" => 1,
		"cw" => 0,
	};
}

function stripCut(primitive: GPUPrimitiveState): int32 {
	const format = primitive.stripIndexFormat;
	if (!isStripTopology(primitive.topology) || format == null) { return STRIP_CUT_DISABLED; }
	return match (format) {
		"uint16" => STRIP_CUT_16,
		"uint32" => STRIP_CUT_32,
	};
}

function semanticIndexOf(shader: ShaderNative, location: int32): int32 {
	for (const attribute of shader.attributes) {
		if (attribute.location == location) { return attribute.semanticIndex; }
	}
	return stopOnMember(
		"vertex attribute shaderLocation (absent from the shader reflection)",
		`${location}`,
	);
}

function stencilFace(
	ref words: int32[PIPELINE_WORDS],
	at: int32,
	face: GPUStencilFaceState,
): void {
	words[at] = stencilOperation(face.failOp ?? DEFAULT_STENCIL_OPERATION);
	words[at + 1] = stencilOperation(face.depthFailOp ?? DEFAULT_STENCIL_OPERATION);
	words[at + 2] = stencilOperation(face.passOp ?? DEFAULT_STENCIL_OPERATION);
	words[at + 3] = compareFunction(face.compare ?? DEFAULT_COMPARE);
}

function pipelineWords(descriptor: GPURenderPipelineDescriptor): int32[PIPELINE_WORDS] {
	let words: int32[PIPELINE_WORDS] = [0];
	words[PIPELINE_TOPOLOGY_TYPE] = topologyType(descriptor.primitive.topology ?? DEFAULT_TOPOLOGY);
	words[PIPELINE_SAMPLE_COUNT] = descriptor.multisample.count;
	words[PIPELINE_CULL] = cullMode(descriptor.primitive.cullMode ?? DEFAULT_CULL_MODE);
	words[PIPELINE_FRONT_CCW] = frontCounterClockwise(
		descriptor.primitive.frontFace ?? DEFAULT_FRONT_FACE,
	);
	words[PIPELINE_DEPTH_BIAS] = descriptor.depthStencil.depthBias;
	words[PIPELINE_STRIP_CUT] = stripCut(descriptor.primitive);
	words[PIPELINE_DEPTH_CLAMP] = descriptor.primitive.unclippedDepth ? 1 : 0;
	words[PIPELINE_WIREFRAME] = descriptor.primitive.polygonMode == "line" ? 1 : 0;
	words[PIPELINE_STENCIL_READ_MASK] = stencil8Mask(descriptor.depthStencil.stencilReadMask);
	words[PIPELINE_STENCIL_WRITE_MASK] = stencil8Mask(descriptor.depthStencil.stencilWriteMask);
	stencilFace(words, PIPELINE_FRONT_FACE, descriptor.depthStencil.stencilFront);
	stencilFace(words, PIPELINE_BACK_FACE, descriptor.depthStencil.stencilBack);
	words[PIPELINE_DSV_FORMAT] = dxgi.UNKNOWN;
	words[PIPELINE_DEPTH_FUNC] = COMPARISON_ALWAYS;
	const depthFormat = descriptor.depthStencil.format;
	if (depthFormat == null) { return words; }
	const info = formatInfo(depthFormat);
	words[PIPELINE_DSV_FORMAT] = info.depthStencil;
	words[PIPELINE_DEPTH_ENABLE] = 1;
	words[PIPELINE_DEPTH_WRITE] = descriptor.depthStencil.depthWriteEnabled ? 1 : 0;
	words[PIPELINE_DEPTH_FUNC] = compareFunction(
		descriptor.depthStencil.depthCompare ?? DEFAULT_COMPARE,
	);
	words[PIPELINE_STENCIL_ENABLE] = info.stencil ? 1 : 0;
	return words;
}

function inputElements(
	ref words: int32[INPUT_ELEMENT_WORDS * GPU_MAX_VERTEX_ATTRIBUTES],
	shader: ShaderNative,
	descriptor: GPURenderPipelineDescriptor,
): int32 {
	let count: int32 = 0;
	for (let b: int32 = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const buffer = descriptor.vertex.buffers[b];
		for (const attribute of buffer.attributes) {
			const format = attribute.format;
			if (format == null) { continue; }
			if (count == GPU_MAX_VERTEX_ATTRIBUTES) {
				stop(
					`pipeline ${labelOf(descriptor.label)} has over ${GPU_MAX_VERTEX_ATTRIBUTES} ` +
						`vertex attributes`,
				);
			}
			const e = count * INPUT_ELEMENT_WORDS;
			words[e] = semanticIndexOf(shader, attribute.shaderLocation);
			words[e + 1] = vertexFormat(format);
			words[e + 2] = b;
			words[e + 3] = attribute.offset;
			words[e + 4] = buffer.stepMode == "instance" ? 1 : 0;
			count += 1;
		}
	}
	return count;
}

function colorTargets(
	ref words: int32[TARGET_WORDS * GPU_MAX_COLOR_ATTACHMENTS],
	descriptor: GPURenderPipelineDescriptor,
): int32 {
	let count: int32 = 0;
	for (let i: int32 = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const target = descriptor.fragment.targets[i];
		const format = target.format;
		if (format == null) { continue; }
		const color: GPUBlendComponent = target.blend.color;
		const alpha: GPUBlendComponent = target.blend.alpha;
		const t = count * TARGET_WORDS;
		words[t] = i;
		words[t + 1] = target.blendEnabled ? 1 : 0;
		words[t + 2] = colorFactor(color.srcFactor ?? DEFAULT_SOURCE_FACTOR);
		words[t + 3] = colorFactor(color.dstFactor ?? DEFAULT_DESTINATION_FACTOR);
		words[t + 4] = blendOperation(color.operation ?? DEFAULT_BLEND_OPERATION);
		words[t + 5] = alphaFactor(alpha.srcFactor ?? DEFAULT_SOURCE_FACTOR);
		words[t + 6] = alphaFactor(alpha.dstFactor ?? DEFAULT_DESTINATION_FACTOR);
		words[t + 7] = blendOperation(alpha.operation ?? DEFAULT_BLEND_OPERATION);
		words[t + 8] = colorWriteBits(target.writeMask);
		words[t + 9] = formatInfo(format).renderTarget;
		count += 1;
	}
	return count;
}

export function renderWords(shader: ShaderNative, descriptor: GPURenderPipelineDescriptor): RenderWords {
	checkedRenderModule(shader.compute);
	let words: RenderWords = {
		state: pipelineWords(descriptor),
		depthBiasSlope: descriptor.depthStencil.depthBiasSlopeScale as float64,
		depthBiasClamp: descriptor.depthStencil.depthBiasClamp as float64,
	};
	words.elementCount = inputElements(words.elements, shader, descriptor);
	words.targetCount = colorTargets(words.targets, descriptor);
	return words;
}

// Keeps `state`, a pipeline made of this descriptor, under `id`.
export function adoptRenderPipeline(
	ref pipelines: Vec<PipelineNative>,
	id: uint32,
	descriptor: GPURenderPipelineDescriptor,
	state: uint64,
): void {
	let native: PipelineNative = {
		state: state,
		topology: primitiveTopology(descriptor.primitive.topology ?? DEFAULT_TOPOLOGY),
	};
	for (let b: int32 = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		native.strides[b] = descriptor.vertex.buffers[b].arrayStride;
	}
	put(pipelines, id, native);
}

export function createRenderPipeline(
	ref pipelines: Vec<PipelineNative>,
	device: uint64,
	signature: uint64,
	shader: ShaderNative,
	id: uint32,
	descriptor: GPURenderPipelineDescriptor,
): Result<void, NativeError> {
	const words = renderWords(shader, descriptor);
	let state: uint64 = 0;
	try checkedFor(dx12RenderPipelineCreate(
		device,
		signature,
		shader.vertex[0],
		shader.vertex.length as uint64,
		shader.pixel[0],
		shader.pixel.length as uint64,
		words.elements[0],
		words.elementCount as uint32,
		words.targets[0],
		words.targetCount as uint32,
		words.state[0],
		PIPELINE_WORDS as uint32,
		words.depthBiasSlope,
		words.depthBiasClamp,
		state,
	), `pipeline ${labelOf(descriptor.label)} built from module ${labelOf(shader.label)}`);
	adoptRenderPipeline(pipelines, id, descriptor, state);
	return Result.ok(null);
}

export function createComputePipeline(
	ref pipelines: Vec<PipelineNative>,
	device: uint64,
	signature: uint64,
	shader: ShaderNative,
	id: uint32,
	descriptor: GPUComputePipelineDescriptor,
): Result<void, NativeError> {
	checkedComputeModule(
		shader.compute,
		entryName(descriptor.compute.entryPoint),
		shader.computeEntry,
	);
	let state: uint64 = 0;
	try checkedFor(
		dx12ComputePipelineCreate(
			device,
			signature,
			shader.computeBytes[0],
			shader.computeBytes.length as uint64,
			state,
		),
		`pipeline ${labelOf(descriptor.label)} built from module ${labelOf(shader.label)}`,
	);
	put(pipelines, id, { state: state, topology: 0 });
	return Result.ok(null);
}
