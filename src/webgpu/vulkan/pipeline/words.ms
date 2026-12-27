import {
	ASPECT_STENCIL,
	LOAD_OP_DONT_CARE,
	LOAD_OP_LOAD,
	STORE_OP_DONT_CARE,
	STORE_OP_STORE,
} from "../constants";
import {
	blendFactor,
	blendOp,
	compareOp,
	cullMode,
	formatInfo,
	frontFace,
	inputRate,
	stencilOp,
	topology,
	vertexFormat,
} from "../conv";
import {
	RenderPassCache,
	colorKeyWords,
	depthKeyWords,
	newPassKey,
	noDepthKeyWords,
	renderPassFor,
	unusedColorKeyWords,
} from "../pass";
import { ResourceError } from "../status";
import { PipelineWords } from "../warmPipelines";
import { VulkanResources } from "../resources";
import {
	DEFAULT_BLEND_OPERATION,
	DEFAULT_COMPARE,
	DEFAULT_CULL_MODE,
	DEFAULT_DESTINATION_FACTOR,
	DEFAULT_FRONT_FACE,
	DEFAULT_SOURCE_FACTOR,
	DEFAULT_STENCIL_OPERATION,
	DEFAULT_STEP_MODE,
	DEFAULT_TOPOLOGY,
	GPURenderPipelineDescriptor,
	GPUStencilFaceState,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	stop,
} from "../../types.ms";
import {
	checkedRenderModule,
	colorWriteBits,
	isStripTopology,
	stencilMask,
} from "../../validate.ms";
import { slotOf } from "../../pool.ms";
import { VulkanPipelines } from "./state";

const VERTEX_BUFFER_WORDS: int32 = 3;
const VERTEX_ATTRIBUTE_WORDS: int32 = 4;
const COLOR_TARGET_WORDS: int32 = 8;
const RENDER_STATE_WORDS: int32 = 22;
const BLEND_ONE: uint32 = 1;
const BLEND_OP_ADD: uint32 = 0;

function colorTargetWords(
	ref words: Vec<uint32>,
	descriptor: GPURenderPipelineDescriptor,
	i: int32,
): void {
	const target = descriptor.fragment.targets[i];
	words.push(target.blendEnabled ? 1 : 0);
	words.push(blendFactor(target.blend.color.srcFactor ?? DEFAULT_SOURCE_FACTOR));
	words.push(blendFactor(target.blend.color.dstFactor ?? DEFAULT_DESTINATION_FACTOR));
	words.push(blendOp(target.blend.color.operation ?? DEFAULT_BLEND_OPERATION));
	words.push(blendFactor(target.blend.alpha.srcFactor ?? DEFAULT_SOURCE_FACTOR));
	words.push(blendFactor(target.blend.alpha.dstFactor ?? DEFAULT_DESTINATION_FACTOR));
	words.push(blendOp(target.blend.alpha.operation ?? DEFAULT_BLEND_OPERATION));
	words.push(colorWriteBits(target.writeMask) as uint32);
}

function unusedTargetWords(ref words: Vec<uint32>): void {
	words.push(0);
	words.push(BLEND_ONE);
	words.push(0);
	words.push(BLEND_OP_ADD);
	words.push(BLEND_ONE);
	words.push(0);
	words.push(BLEND_OP_ADD);
	words.push(0);
}

function stencilFaceWords(ref words: Vec<uint32>, face: GPUStencilFaceState): void {
	words.push(stencilOp(face.failOp ?? DEFAULT_STENCIL_OPERATION));
	words.push(stencilOp(face.passOp ?? DEFAULT_STENCIL_OPERATION));
	words.push(stencilOp(face.depthFailOp ?? DEFAULT_STENCIL_OPERATION));
	words.push(compareOp(face.compare ?? DEFAULT_COMPARE) as uint32);
}

function stateWords(
	descriptor: GPURenderPipelineDescriptor,
	depth: boolean,
	stencil: boolean,
): Vec<uint32> {
	const strip = isStripTopology(descriptor.primitive.topology);
	const ds = descriptor.depthStencil;
	let words: Vec<uint32> = [];
	words.push(topology(descriptor.primitive.topology ?? DEFAULT_TOPOLOGY));
	words.push(strip ? 1 : 0);
	words.push(cullMode(descriptor.primitive.cullMode ?? DEFAULT_CULL_MODE));
	words.push(frontFace(descriptor.primitive.frontFace ?? DEFAULT_FRONT_FACE));
	words.push(descriptor.multisample.count as uint32);
	words.push(depth ? 1 : 0);
	words.push(depth && ds.depthWriteEnabled ? 1 : 0);
	words.push(compareOp(ds.depthCompare ?? DEFAULT_COMPARE) as uint32);
	words.push(stencil ? 1 : 0);
	stencilFaceWords(words, ds.stencilFront);
	stencilFaceWords(words, ds.stencilBack);
	words.push(stencilMask(ds.stencilReadMask));
	words.push(stencilMask(ds.stencilWriteMask));
	words.push(ds.depthBias as uint32);
	words.push(descriptor.primitive.unclippedDepth ? 1 : 0);
	words.push(descriptor.primitive.polygonMode == "line" ? 1 : 0);
	if (words.length != RENDER_STATE_WORDS) {
		stop(`vulkan: render state has ${words.length} words, not ${RENDER_STATE_WORDS}`);
	}
	return words;
}

function vertexWords(
	descriptor: GPURenderPipelineDescriptor,
	ref bufferCount: uint32,
	ref attributeCount: uint32,
): Vec<uint32> {
	let buffers: Vec<uint32> = [];
	let attributes: Vec<uint32> = [];
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const layout = descriptor.vertex.buffers[b];
		let used = false;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const attribute = layout.attributes[a];
			if (attribute.format == null) { continue; }
			attributes.push(attribute.shaderLocation as uint32);
			attributes.push(b as uint32);
			attributes.push(vertexFormat(attribute.format));
			attributes.push(attribute.offset as uint32);
			used = true;
		}
		if (!used) { continue; }
		buffers.push(b as uint32);
		buffers.push(layout.arrayStride as uint32);
		buffers.push(inputRate(layout.stepMode ?? DEFAULT_STEP_MODE));
	}
	bufferCount = (buffers.length / VERTEX_BUFFER_WORDS) as uint32;
	attributeCount = (attributes.length / VERTEX_ATTRIBUTE_WORDS) as uint32;
	for (const word of attributes) { buffers.push(word); }
	buffers.push(0);
	return buffers;
}

// Vulkan render pass compatibility ignores load and store ops, so any pass with these formats,
// sample counts and holes takes the pipeline.
function compatiblePass(
	ref r: VulkanResources,
	ref cache: RenderPassCache,
	descriptor: GPURenderPipelineDescriptor,
	ref targets: Vec<uint32>,
	ref depth: boolean,
	ref stencil: boolean,
): Result<uint64, ResourceError> {
	const samples = descriptor.multisample.count;
	let key = newPassKey();
	let colors = 0;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (descriptor.fragment.targets[i].format != null) { colors = i + 1; }
	}
	for (let i = 0; i < colors; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (format == null) {
			unusedColorKeyWords(key);
			unusedTargetWords(targets);
			continue;
		}
		const info = formatInfo(format, r.depthStencil);
		if (info.depth) { stop(`fragment.targets[${i}].format is a depth format`); }
		colorKeyWords(key, info.native, samples, LOAD_OP_LOAD, STORE_OP_STORE, 0);
		colorTargetWords(targets, descriptor, i);
	}
	const depthFormat = descriptor.depthStencil.format;
	if (depthFormat != null) {
		const info = formatInfo(depthFormat, r.depthStencil);
		if (!info.depth) { stop("depthStencil.format is not a depth format"); }
		depth = true;
		stencil = (info.aspect & ASPECT_STENCIL) != 0;
		depthKeyWords(
			key,
			info.native,
			samples,
			LOAD_OP_LOAD,
			STORE_OP_STORE,
			stencil ? LOAD_OP_LOAD : LOAD_OP_DONT_CARE,
			stencil ? STORE_OP_STORE : STORE_OP_DONT_CARE,
			false,
		);
	} else {
		noDepthKeyWords(key);
	}
	if (targets.length == 0) { targets.push(0); }
	return renderPassFor(cache, key);
}

export function pipelineWords(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	ref cache: RenderPassCache,
	descriptor: GPURenderPipelineDescriptor,
): Result<PipelineWords, ResourceError> {
	const shader = p.shaders[slotOf(descriptor.vertex.module.id)];
	checkedRenderModule(shader.compute);
	let targets: Vec<uint32> = [];
	let depth = false;
	let stencil = false;
	const renderPass = try compatiblePass(r, cache, descriptor, targets, depth, stencil);
	const state = stateWords(descriptor, depth, stencil);
	let bufferCount: uint32 = 0;
	let attributeCount: uint32 = 0;
	const vertex = vertexWords(descriptor, bufferCount, attributeCount);
	return Result.ok({
		layout: shader.layout,
		renderPass: renderPass,
		vertexModule: shader.vertexOrCompute,
		vertexEntry: shader.vertexEntry,
		fragmentModule: shader.fragment,
		fragmentEntry: shader.fragmentEntry,
		state: state,
		vertex: vertex,
		bufferCount: bufferCount,
		attributeCount: attributeCount,
		targetCount: (targets.length / COLOR_TARGET_WORDS) as uint32,
		targets: targets,
		depthBiasSlope: descriptor.depthStencil.depthBiasSlopeScale,
		depthBiasClamp: descriptor.depthStencil.depthBiasClamp,
	});
}
