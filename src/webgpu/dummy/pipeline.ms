import {
	GPUComputePipelineDescriptor,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	textureFormatFacts,
} from "../types.ms";
import { checkedComputeModule, checkedRenderModule } from "../validate.ms";
import { entryPoint } from "../validate/shader.ms";
import { put, shaderRecords, slotIndex, slotOf, vacate } from "../pool.ms";
import { shaders } from "./shader";
import { stop, stopOnMember } from "./stop";

struct PipelineSlot {
	shader: uint32;
	compute: boolean;
	strides: int32[2];
	unclippedDepth: boolean;
	wireframe: boolean;
}

export let pipelines: Vec<PipelineSlot> = [{}];

// Off, pipelines are made in place; on, an asked one waits until finishAskedPipelines finds it
// started.
let asks: boolean = false;
let asked: int32 = 0;
let started: int32 = 0;
let finished: int32 = 0;

export function holdAskedPipelines(on: boolean): void {
	asks = on;
	started = asked;
	finished = asked;
}

export function finishAskedPipelines(): void { finished = started; }

export function askedPipelinesFinished(): boolean { return finished == asked; }

export function startAskedPipelines(): void { started = asked; }

export function askRenderPipeline(_descriptor: GPURenderPipelineDescriptor): int32 {
	if (!asks) { return 0; }
	asked++;
	return asked;
}

export function renderPipelineWaits(ticket: int32): boolean {
	startAskedPipelines();
	return ticket > finished;
}

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.vertex.module.id);
	checkedRenderModule(shaders[s].compute);
	let slot: PipelineSlot = {
		shader: descriptor.vertex.module.id,
	};
	describeVertexLayout(descriptor, slot);
	describeColorTargets(descriptor);
	describeDepthStencil(descriptor);
	slot.unclippedDepth = descriptor.primitive.unclippedDepth;
	slot.wireframe = descriptor.primitive.polygonMode == "line";
	const sampleCount = descriptor.multisample.count;
	if (sampleCount != 1 && sampleCount != 4) {
		stopOnMember("multisample.count", `${sampleCount}`);
	}
	put(pipelines, id, slot);
}

function describeVertexLayout(
	descriptor: GPURenderPipelineDescriptor,
	ref slot: PipelineSlot,
): void {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		let used = false;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const format = descriptor.vertex.buffers[b].attributes[a].format;
			if (format == null) { continue; }
			const location = descriptor.vertex.buffers[b].attributes[a].shaderLocation;
			if (location < 0 || location >= GPU_MAX_VERTEX_ATTRIBUTES) {
				stopOnMember("vertex attribute shaderLocation", `${location}`);
			}
			used = true;
		}
		const stride = descriptor.vertex.buffers[b].arrayStride;
		if (used || stride != 0) {
			if (stride <= 0) { stop(`vertex.buffers[${b}] has attributes and no arrayStride`); }
			slot.strides[b] = stride;
		}
	}
}

function describeColorTargets(descriptor: GPURenderPipelineDescriptor): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (format == null) { continue; }
		const info = textureFormatFacts(format);
		if (info.depth) { stopOnMember(`fragment.targets[${i}].format`, format); }
	}
}

function describeDepthStencil(descriptor: GPURenderPipelineDescriptor): void {
	const depthFormat = descriptor.depthStencil.format;
	if (depthFormat == null) { return; }
	const info = textureFormatFacts(depthFormat);
	if (!info.depth) { stopOnMember("depthStencil.format", depthFormat); }
}

// Whether a render pipeline was made with primitive.polygonMode "line".
export function pipelineWireframe(id: uint32): boolean {
	return pipelines[slotOf(id)].wireframe;
}

// The primitive.unclippedDepth a render pipeline was made with.
export function pipelineUnclippedDepth(id: uint32): boolean {
	return pipelines[slotOf(id)].unclippedDepth;
}

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	vacate(pipelines, pipeline.id);
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.compute.module.id);
	const entry = entryPoint(descriptor.compute.entryPoint);
	checkedComputeModule(shaders[s].compute, entry, shaders[s].computeEntry);
	const slot: PipelineSlot = { shader: descriptor.compute.module.id, compute: true };
	put(pipelines, id, slot);
}
