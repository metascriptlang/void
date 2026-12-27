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
	GPUColorTargetState,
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
	WgBlend,
	WgColorTarget,
	WgDepthStencil,
	WgPipelineImpl,
	WgPipelineState,
	WgStencilFace,
	WgVertexBuffer,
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

function stateOf(descriptor: GPURenderPipelineDescriptor): WgPipelineState {
	const primitive = descriptor.primitive;
	let state: WgPipelineState = {};
	state.topology = primitiveTopology(primitive.topology ?? DEFAULT_TOPOLOGY) as int32;
	state.stripIndexFormat = stripIndexFormatOf(primitive);
	state.cullMode = cullMode(primitive.cullMode ?? DEFAULT_CULL_MODE) as int32;
	state.frontFace = frontFace(primitive.frontFace ?? DEFAULT_FRONT_FACE) as int32;
	state.unclippedDepth = primitive.unclippedDepth ? 1 : 0;
	state.sampleCount = descriptor.multisample.count;
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		state.buffers[b] = vertexBufferOf(descriptor, b);
		if (state.buffers[b].arrayStride != 0 || state.buffers[b].attributeCount != 0) {
			state.bufferCount = b + 1;
		}
	}
	const depthFormat = descriptor.depthStencil.format;
	if (depthFormat != null) {
		state.depthStencil = depthStencilOf(descriptor.depthStencil, depthFormat);
	}
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (format == null) { continue; }
		state.targets[i] = colorTargetOf(descriptor.fragment.targets[i], i, format);
		state.targetCount = i + 1;
	}
	return state;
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
	const state = stateOf(descriptor);
	wgAskPipeline(
		shaders[s].vertex,
		shaders[s].vertexEntry,
		shaders[s].fragment,
		shaders[s].fragmentEntry,
		shaders[s].groupLayouts[GPU_UNIFORM_GROUP],
		shaders[s].groupLayouts[GPU_RESOURCE_GROUP],
		state,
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
		const state = stateOf(descriptor);
		native = wgCreatePipeline(
			shaders[s].vertex,
			shaders[s].vertexEntry,
			shaders[s].fragment,
			shaders[s].fragmentEntry,
			shaders[s].groupLayouts[GPU_UNIFORM_GROUP],
			shaders[s].groupLayouts[GPU_RESOURCE_GROUP],
			state,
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

function depthStencilOf(state: GPUDepthStencilState, format: GPUTextureFormat): WgDepthStencil {
	const info = formatInfo(format);
	if (!info.depth) { stopOnMember("depthStencil.format", format); }
	return {
		format: info.native as int32,
		writeEnabled: state.depthWriteEnabled ? 1 : 0,
		compare: compareFunction(state.depthCompare ?? DEFAULT_COMPARE) as int32,
		stencilReadMask: stencil8Mask(state.stencilReadMask),
		stencilWriteMask: stencil8Mask(state.stencilWriteMask),
		bias: state.depthBias,
		biasSlopeScale: state.depthBiasSlopeScale,
		biasClamp: state.depthBiasClamp,
		front: stencilFaceOf(state.stencilFront),
		back: stencilFaceOf(state.stencilBack),
	};
}

function stencilFaceOf(face: GPUStencilFaceState): WgStencilFace {
	return {
		compare: compareFunction(face.compare ?? DEFAULT_COMPARE) as int32,
		failOp: stencilOperation(face.failOp ?? DEFAULT_STENCIL_OPERATION) as int32,
		depthFailOp: stencilOperation(face.depthFailOp ?? DEFAULT_STENCIL_OPERATION) as int32,
		passOp: stencilOperation(face.passOp ?? DEFAULT_STENCIL_OPERATION) as int32,
	};
}

function stripIndexFormatOf(state: GPUPrimitiveState): int32 {
	const format = state.stripIndexFormat;
	if (format == null) { return 0; }
	return indexFormat(format) as int32;
}

function vertexBufferOf(descriptor: GPURenderPipelineDescriptor, b: int32): WgVertexBuffer {
	const source = descriptor.vertex.buffers[b];
	let buffer: WgVertexBuffer = {};
	buffer.arrayStride = source.arrayStride;
	buffer.stepMode = stepMode(source.stepMode ?? DEFAULT_STEP_MODE) as int32;
	for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
		const format = source.attributes[a].format;
		if (format == null) { continue; }
		buffer.attributes[buffer.attributeCount] = {
			format: vertexFormat(format) as int32,
			offset: source.attributes[a].offset,
			shaderLocation: source.attributes[a].shaderLocation,
		};
		buffer.attributeCount += 1;
	}
	return buffer;
}

function colorTargetOf(
	target: GPUColorTargetState,
	i: int32,
	format: GPUTextureFormat,
): WgColorTarget {
	const info = formatInfo(format);
	if (info.depth) { stopOnMember(`fragment.targets[${i}].format`, format); }
	refuse(float32BlendRefusal(target, i, cachedFeatures()));
	return {
		format: info.native as int32,
		writeMask: colorWriteBits(target.writeMask),
		blendEnabled: target.blendEnabled ? 1 : 0,
		color: blendOf(target.blend.color),
		alpha: blendOf(target.blend.alpha),
	};
}

function blendOf(component: GPUBlendComponent): WgBlend {
	return {
		operation: blendOperation(component.operation ?? DEFAULT_BLEND_OPERATION) as int32,
		srcFactor: blendFactor(component.srcFactor ?? DEFAULT_SOURCE_FACTOR) as int32,
		dstFactor: blendFactor(component.dstFactor ?? DEFAULT_DESTINATION_FACTOR) as int32,
	};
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
