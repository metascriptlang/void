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
	GPUBlendComponent,
	GPUComputePipelineDescriptor,
	GPUDepthStencilState,
	GPUPrimitiveState,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUStencilFaceState,
	GPUTextureFormat,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	labelOf,
	labelText,
	refuse,
} from "../types.ms";
import {
	cachedFeatures,
	checkedComputeModule,
	checkedRenderModule,
	colorWriteBits,
	stencil8Mask,
} from "../validate.ms";
import { entryPoint } from "../validate/shader.ms";
import { float32BlendRefusal } from "../validate/webgpuRules.ms";
import { pipelineRecords, put, shaderRecords, slotIndex, vacate } from "../pool.ms";
import {
	PL_BUFFERS,
	PL_BUFFER_COUNT,
	PL_BUFFER_STRIDE,
	PL_CULL_MODE,
	PL_DEPTH_BIAS,
	PL_DEPTH_COMPARE,
	PL_DEPTH_FORMAT,
	PL_DEPTH_WRITE,
	PL_FRONT_FACE,
	PL_SAMPLE_COUNT,
	PL_SIZE,
	PL_STENCIL_BACK,
	PL_STENCIL_FRONT,
	PL_STENCIL_READ_MASK,
	PL_STENCIL_WRITE_MASK,
	PL_STRIP_INDEX_FORMAT,
	PL_TARGETS,
	PL_TARGET_COUNT,
	PL_TARGET_STRIDE,
	PL_TOPOLOGY,
	PL_UNCLIPPED_DEPTH,
} from "./constants";
import {
	blendFactor,
	blendOperation,
	compareFunction,
	cullMode,
	formatInfo,
	frontFace,
	indexFormat,
	primitiveTopology,
	stencilOperation,
	stepMode,
	vertexFormat,
} from "./conv";
import { shaders } from "./shader";
import { stop, stopOnMember } from "./stop";
import {
	WgPipelineImpl,
	wgAskPipeline,
	wgCreateComputePipeline,
	wgCreatePipeline,
	wgProcessors,
	wgReleaseComputePipeline,
	wgReleasePipeline,
} from "./wgpu.h";
import {
	answerPipeline, dropPipelines, giveUpPipeline, mostCompiling, pipelineWaits, queuePipeline, startWaiting,
} from "../askedPipelines.ms";

struct PipelineSlot {
	shader: uint32;
	native: Ptr<WgPipelineImpl>;
	compute: boolean;
}

export let pipelines: Vec<PipelineSlot> = [{}];

struct PipelineParts {
	state: int32[];
	depthBias: float64[2];
}

function partsOf(descriptor: GPURenderPipelineDescriptor): PipelineParts {
	const state = new Array<int32>(PL_SIZE);
	let depthBias: float64[2] = [0, 0];
	const topology = primitiveTopology(descriptor.primitive.topology ?? DEFAULT_TOPOLOGY);
	const stripIndexFormat = stripIndexFormatOf(descriptor.primitive);
	state[PL_BUFFER_COUNT] = describeVertexBuffers(descriptor, state);
	const depthFormat = descriptor.depthStencil.format;
	if (depthFormat != null) {
		packDepthStencil(state, descriptor.depthStencil, depthFormat);
		depthBias[0] = descriptor.depthStencil.depthBiasSlopeScale;
		depthBias[1] = descriptor.depthStencil.depthBiasClamp;
	}
	state[PL_TARGET_COUNT] = describeColorTargets(descriptor, state);
	state[PL_TOPOLOGY] = topology as int32;
	state[PL_STRIP_INDEX_FORMAT] = stripIndexFormat;
	state[PL_CULL_MODE] = cullMode(descriptor.primitive.cullMode ?? DEFAULT_CULL_MODE) as int32;
	state[PL_FRONT_FACE] = frontFace(descriptor.primitive.frontFace ?? DEFAULT_FRONT_FACE) as int32;
	state[PL_UNCLIPPED_DEPTH] = descriptor.primitive.unclippedDepth ? 1 : 0;
	state[PL_SAMPLE_COUNT] = descriptor.multisample.count;
	return { state: state, depthBias: depthBias };
}

struct MadePipeline {
	ticket: int32;
	native: Ptr<WgPipelineImpl>;
}

// What each ticket left until createRenderPipeline takes it.
let made: Vec<MadePipeline> = [];

@exportName("wgPipelineAnswer")
export function takeAnswer(ticket: int32, native: Ptr<WgPipelineImpl>): void {
	if (!answerPipeline(ticket)) { wgReleasePipeline(native); }
	else if (native != null) { made.push({ ticket: ticket, native: native }); }
	startAskedPipelines();
}

export function dropAskedPipelines(): void {
	dropPipelines();
	for (const kept of made) { wgReleasePipeline(kept.native); }
	made = [];
}

function takeMade(ticket: int32): Ptr<WgPipelineImpl> {
	giveUpPipeline(ticket);
	const at = made.findIndex((kept) => kept.ticket == ticket);
	if (at < 0) { return null as unknown as Ptr<WgPipelineImpl>; }
	const native = made[at].native;
	made.splice(at, 1);
	return native;
}

function askNow(ticket: int32, descriptor: GPURenderPipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.vertex.module.id);
	const parts = partsOf(descriptor);
	wgAskPipeline(
		shaders[s].vertex,
		shaders[s].vertexEntry,
		shaders[s].fragment,
		shaders[s].fragmentEntry,
		shaders[s].groupLayouts[GPU_UNIFORM_GROUP],
		shaders[s].groupLayouts[GPU_RESOURCE_GROUP],
		parts.state[0],
		parts.depthBias[0],
		labelText(descriptor.label),
		ticket,
	);
}

export function askRenderPipeline(descriptor: GPURenderPipelineDescriptor): int32 {
	checkedRenderModule(shaders[shaderRecords.slotIndex(descriptor.vertex.module.id)].compute != null);
	return queuePipeline(descriptor.vertex.module.id, (ticket) => askNow(ticket, descriptor));
}

export function startAskedPipelines(): void {
	startWaiting(mostCompiling(wgProcessors()));
}

export function renderPipelineWaits(ticket: int32): boolean {
	startAskedPipelines();
	return pipelineWaits(ticket);
}

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.vertex.module.id);
	checkedRenderModule(shaders[s].compute != null);
	let native: Ptr<WgPipelineImpl> = takeMade(descriptor.asked);
	if (native == null) {
		const parts = partsOf(descriptor);
		native = wgCreatePipeline(
			shaders[s].vertex,
			shaders[s].vertexEntry,
			shaders[s].fragment,
			shaders[s].fragmentEntry,
			shaders[s].groupLayouts[GPU_UNIFORM_GROUP],
			shaders[s].groupLayouts[GPU_RESOURCE_GROUP],
			parts.state[0],
			parts.depthBias[0],
			labelText(descriptor.label),
		);
	}
	if (native == null) {
		stop(`wgpuDeviceCreateRenderPipeline failed for ${labelOf(descriptor.label)}`);
	}
	const slot: PipelineSlot = {
		shader: descriptor.vertex.module.id,
		native: native,
	};
	put(pipelines, id, slot);
}

function packDepthStencil(
	state: int32[],
	depthStencil: GPUDepthStencilState,
	format: GPUTextureFormat,
): void {
	const info = formatInfo(format);
	if (!info.depth) { stopOnMember("depthStencil.format", format); }
	state[PL_DEPTH_FORMAT] = info.native as int32;
	state[PL_DEPTH_WRITE] = depthStencil.depthWriteEnabled ? 1 : 0;
	state[PL_DEPTH_COMPARE] = compareFunction(
		depthStencil.depthCompare ?? DEFAULT_COMPARE,
	) as int32;
	state[PL_STENCIL_READ_MASK] = stencil8Mask(depthStencil.stencilReadMask);
	state[PL_STENCIL_WRITE_MASK] = stencil8Mask(depthStencil.stencilWriteMask);
	state[PL_DEPTH_BIAS] = depthStencil.depthBias;
	packStencilFace(
		state,
		PL_STENCIL_FRONT,
		depthStencil.stencilFront,
		"depthStencil.stencilFront",
	);
	packStencilFace(state, PL_STENCIL_BACK, depthStencil.stencilBack, "depthStencil.stencilBack");
}

function packStencilFace(
	state: int32[],
	at: int32,
	face: GPUStencilFaceState,
	member: string,
): void {
	state[at] = compareFunction(face.compare ?? DEFAULT_COMPARE) as int32;
	state[at + 1] = stencilOperation(face.failOp ?? DEFAULT_STENCIL_OPERATION) as int32;
	state[at + 2] = stencilOperation(face.depthFailOp ?? DEFAULT_STENCIL_OPERATION) as int32;
	state[at + 3] = stencilOperation(face.passOp ?? DEFAULT_STENCIL_OPERATION) as int32;
}

function stripIndexFormatOf(state: GPUPrimitiveState): int32 {
	const format = state.stripIndexFormat;
	if (format == null) { return 0; }
	return indexFormat(format) as int32;
}

function describeVertexBuffers(descriptor: GPURenderPipelineDescriptor, state: int32[]): int32 {
	let count = 0;
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const stride = descriptor.vertex.buffers[b].arrayStride;
		let used = stride != 0;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			if (descriptor.vertex.buffers[b].attributes[a].format != null) { used = true; }
		}
		if (!used) { continue; }
		const at = PL_BUFFERS + b * PL_BUFFER_STRIDE;
		state[at] = stride;
		state[at + 1] = stepMode(
			descriptor.vertex.buffers[b].stepMode ?? DEFAULT_STEP_MODE,
		) as int32;
		let attributes = 0;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const format = descriptor.vertex.buffers[b].attributes[a].format;
			if (format == null) { continue; }
			const to = at + 3 + attributes * 3;
			state[to] = vertexFormat(format) as int32;
			state[to + 1] = descriptor.vertex.buffers[b].attributes[a].offset;
			state[to + 2] = descriptor.vertex.buffers[b].attributes[a].shaderLocation;
			attributes += 1;
		}
		state[at + 2] = attributes;
		count = b + 1;
	}
	return count;
}

function describeColorTargets(descriptor: GPURenderPipelineDescriptor, state: int32[]): int32 {
	let count = 0;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (format == null) { continue; }
		const member = `fragment.targets[${i}].format`;
		const info = formatInfo(format);
		if (info.depth) { stopOnMember(member, format); }
		refuse(float32BlendRefusal(descriptor.fragment.targets[i], i, cachedFeatures()));
		const color: GPUBlendComponent = descriptor.fragment.targets[i].blend.color;
		const alpha: GPUBlendComponent = descriptor.fragment.targets[i].blend.alpha;
		const writeMask = descriptor.fragment.targets[i].writeMask;
		const at = PL_TARGETS + i * PL_TARGET_STRIDE;
		state[at] = info.native as int32;
		state[at + 1] = descriptor.fragment.targets[i].blendEnabled ? 1 : 0;
		state[at + 2] = blendOperation(color.operation ?? DEFAULT_BLEND_OPERATION) as int32;
		state[at + 3] = blendFactor(color.srcFactor ?? DEFAULT_SOURCE_FACTOR) as int32;
		state[at + 4] = blendFactor(color.dstFactor ?? DEFAULT_DESTINATION_FACTOR) as int32;
		state[at + 5] = blendOperation(alpha.operation ?? DEFAULT_BLEND_OPERATION) as int32;
		state[at + 6] = blendFactor(alpha.srcFactor ?? DEFAULT_SOURCE_FACTOR) as int32;
		state[at + 7] = blendFactor(alpha.dstFactor ?? DEFAULT_DESTINATION_FACTOR) as int32;
		state[at + 9] = colorWriteBits(writeMask);
		count = i + 1;
	}
	return count;
}

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	const index = pipelineRecords.slotIndex(pipeline.id);
	if (pipelines[index].compute) {
		wgReleaseComputePipeline(pipelines[index].native);
	} else {
		wgReleasePipeline(pipelines[index].native);
	}
	vacate(pipelines, pipeline.id);
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.compute.module.id);
	const entry = entryPoint(descriptor.compute.entryPoint);
	checkedComputeModule(shaders[s].compute != null, entry, shaders[s].computeEntry);
	const native = wgCreateComputePipeline(
		shaders[s].compute,
		shaders[s].computeEntry,
		shaders[s].groupLayouts[GPU_UNIFORM_GROUP],
		shaders[s].groupLayouts[GPU_RESOURCE_GROUP],
		labelText(descriptor.label),
	);
	if (native == null) {
		stop(`wgpuDeviceCreateComputePipeline failed for ${labelOf(descriptor.label)}`);
	}
	const slot: PipelineSlot = {
		shader: descriptor.compute.module.id,
		native: native,
		compute: true,
	};
	put(pipelines, id, slot);
}
