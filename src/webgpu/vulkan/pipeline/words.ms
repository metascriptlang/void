import { vulkanRenderPassCreate } from "../vulkan.h";
import {
	ASPECT_STENCIL,
	LOAD_OP_DONT_CARE,
	LOAD_OP_LOAD,
	STORE_OP_DONT_CARE,
	STORE_OP_STORE,
	blendOp,
	cullMode,
	destinationFactor,
	formatInfo,
	frontFace,
	inputRate,
	pipelineCompare,
	sourceFactor,
	stencilOp,
	topology,
	vertexFormat,
} from "../conv";
import {
	RenderPassCache,
	cachedPass,
	colorKeyWords,
	depthKeyWords,
	newPassKey,
	noDepthKeyWords,
	rememberPass,
	unusedColorKeyWords,
} from "../pass";
import { ResourceError, VulkanResources, checked } from "../resources";
import { PipelineWords } from "../warmPipelines";
import {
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

@passC("-I../../../../deps/vulkan-headers/include");

const VERTEX_BUFFER_WORDS: int32 = 3;
const VERTEX_ATTRIBUTE_WORDS: int32 = 4;
const COLOR_TARGET_WORDS: int32 = 8;
const RENDER_STATE_WORDS: int32 = 22;
const BLEND_ONE: uint32 = 1;
const BLEND_OP_ADD: uint32 = 0;

function colorTargetWords(ref words: Vec<uint32>, descriptor: GPURenderPipelineDescriptor, i: int32): void {
	const target = descriptor.fragment.targets[i];
	const member = `fragment.targets[${i}]`;
	words.push(target.blendEnabled ? 1 : 0);
	words.push(sourceFactor(target.blend.color.srcFactor, `${member}.blend.color.srcFactor`));
	words.push(destinationFactor(target.blend.color.dstFactor, `${member}.blend.color.dstFactor`));
	words.push(blendOp(target.blend.color.operation ?? "add", `${member}.blend.color.operation`));
	words.push(sourceFactor(target.blend.alpha.srcFactor, `${member}.blend.alpha.srcFactor`));
	words.push(destinationFactor(target.blend.alpha.dstFactor, `${member}.blend.alpha.dstFactor`));
	words.push(blendOp(target.blend.alpha.operation ?? "add", `${member}.blend.alpha.operation`));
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

function stencilFaceWords(ref words: Vec<uint32>, face: GPUStencilFaceState, member: string): void {
	words.push(stencilOp(face.failOp ?? "keep", `${member}.failOp`));
	words.push(stencilOp(face.passOp ?? "keep", `${member}.passOp`));
	words.push(stencilOp(face.depthFailOp ?? "keep", `${member}.depthFailOp`));
	words.push(pipelineCompare(face.compare, `${member}.compare`));
}

function stateWords(descriptor: GPURenderPipelineDescriptor, depth: boolean, stencil: boolean): Vec<uint32> {
	const strip = isStripTopology(descriptor.primitive.topology);
	const ds = descriptor.depthStencil;
	let words: Vec<uint32> = [];
	words.push(topology(descriptor.primitive.topology));
	words.push(strip ? 1 : 0);
	words.push(cullMode(descriptor.primitive.cullMode));
	words.push(frontFace(descriptor.primitive.frontFace));
	words.push(descriptor.multisample.count as uint32);
	words.push(depth ? 1 : 0);
	words.push(depth && ds.depthWriteEnabled ? 1 : 0);
	words.push(pipelineCompare(ds.depthCompare, "depthStencil.depthCompare"));
	words.push(stencil ? 1 : 0);
	stencilFaceWords(words, ds.stencilFront, "depthStencil.stencilFront");
	stencilFaceWords(words, ds.stencilBack, "depthStencil.stencilBack");
	words.push(stencilMask(ds.stencilReadMask));
	words.push(stencilMask(ds.stencilWriteMask));
	words.push(ds.depthBias as uint32);
	words.push(descriptor.primitive.unclippedDepth ? 1 : 0);
	words.push(descriptor.primitive.polygonMode == "line" ? 1 : 0);
	if (words.length != RENDER_STATE_WORDS) { stop(`vulkan: render state has ${words.length} words, not ${RENDER_STATE_WORDS}`); }
	return words;
}

function vertexWords(descriptor: GPURenderPipelineDescriptor, ref bufferCount: uint32, ref attributeCount: uint32): Vec<uint32> {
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
			attributes.push(vertexFormat(attribute.format, `vertex.buffers[${b}].attributes[${a}].format`));
			attributes.push(attribute.offset as uint32);
			used = true;
		}
		if (!used) { continue; }
		buffers.push(b as uint32);
		buffers.push(layout.arrayStride as uint32);
		buffers.push(inputRate(layout.stepMode, `vertex.buffers[${b}].stepMode`));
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
		const info = formatInfo(format, r.depthStencil, `fragment.targets[${i}].format`);
		if (info.depth) { stop(`fragment.targets[${i}].format is a depth format`); }
		colorKeyWords(key, info.native, samples, LOAD_OP_LOAD, STORE_OP_STORE, 0);
		colorTargetWords(targets, descriptor, i);
	}
	const depthFormat = descriptor.depthStencil.format;
	if (depthFormat != null) {
		const info = formatInfo(depthFormat, r.depthStencil, "depthStencil.format");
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
	let native = cache.cachedPass(key);
	if (native == 0) {
		try checked(vulkanRenderPassCreate(key[0], key.length as uint32, native));
		rememberPass(cache, key, native);
	}
	return Result.ok(native);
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
