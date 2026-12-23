import {
	GPUBlendComponent,
	GPUComputePipelineDescriptor,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUStencilFaceState,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
} from "../types.ms";
import { checkedComputeModule, checkedRenderModule } from "../validate.ms";
import { put, shaderRecords, slotIndex, slotOf, vacate } from "../pool.ms";
import {
	blendFactor,
	blendOperation,
	compareFunction,
	formatInfo,
	primitiveType,
	stencilOperation,
	vertexFormat,
} from "./conv";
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
	primitiveType(descriptor.primitive.topology);
	const cull: string | null = descriptor.primitive.cullMode;
	if (cull != null && cull != "none" && cull != "front" && cull != "back") { stopOnMember("primitive.cullMode", cull); }
	const face: string | null = descriptor.primitive.frontFace;
	if (face != null && face != "ccw" && face != "cw") { stopOnMember("primitive.frontFace", face); }
	slot.unclippedDepth = descriptor.primitive.unclippedDepth;
	slot.wireframe = descriptor.primitive.polygonMode == "line";
	const sampleCount = descriptor.multisample.count;
	if (sampleCount != 1 && sampleCount != 4) { stopOnMember("multisample.count", `${sampleCount}`); }
	put(pipelines, id, slot);
}

function describeVertexLayout(descriptor: GPURenderPipelineDescriptor, ref slot: PipelineSlot): void {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const stepMode: string | null = descriptor.vertex.buffers[b].stepMode;
		if (stepMode != null && stepMode != "vertex" && stepMode != "instance") {
			stopOnMember("vertex.buffers stepMode", stepMode);
		}
		let used = false;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const format = descriptor.vertex.buffers[b].attributes[a].format;
			if (format == null) { continue; }
			vertexFormat(format);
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
		const info = formatInfo(format, `fragment.targets[${i}].format`);
		if (info.depth) { stopOnMember(`fragment.targets[${i}].format`, format); }
		const color: GPUBlendComponent = descriptor.fragment.targets[i].blend.color;
		const alpha: GPUBlendComponent = descriptor.fragment.targets[i].blend.alpha;
		blendFactor(color.srcFactor, "blend.color.srcFactor");
		blendFactor(color.dstFactor, "blend.color.dstFactor");
		blendOperation(color.operation ?? "", "blend.color.operation");
		blendFactor(alpha.srcFactor, "blend.alpha.srcFactor");
		blendFactor(alpha.dstFactor, "blend.alpha.dstFactor");
		blendOperation(alpha.operation ?? "", "blend.alpha.operation");
	}
}

function describeDepthStencil(descriptor: GPURenderPipelineDescriptor): void {
	const depthFormat = descriptor.depthStencil.format;
	if (depthFormat == null) { return; }
	const info = formatInfo(depthFormat, "depthStencil.format");
	if (!info.depth) { stopOnMember("depthStencil.format", depthFormat); }
	compareFunction(descriptor.depthStencil.depthCompare, "depthStencil.depthCompare");
	const front: GPUStencilFaceState = descriptor.depthStencil.stencilFront;
	const back: GPUStencilFaceState = descriptor.depthStencil.stencilBack;
	stencilOperation(front.failOp ?? "", "depthStencil.stencilFront.failOp");
	stencilOperation(front.depthFailOp ?? "", "depthStencil.stencilFront.depthFailOp");
	stencilOperation(front.passOp ?? "", "depthStencil.stencilFront.passOp");
	compareFunction(front.compare, "depthStencil.stencilFront.compare");
	stencilOperation(back.failOp ?? "", "depthStencil.stencilBack.failOp");
	stencilOperation(back.depthFailOp ?? "", "depthStencil.stencilBack.depthFailOp");
	stencilOperation(back.passOp ?? "", "depthStencil.stencilBack.passOp");
	compareFunction(back.compare, "depthStencil.stencilBack.compare");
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
	const entry = descriptor.compute.entryPoint == "" ? "main" : descriptor.compute.entryPoint;
	checkedComputeModule(shaders[s].compute, entry, shaders[s].computeEntry);
	const slot: PipelineSlot = { shader: descriptor.compute.module.id, compute: true };
	put(pipelines, id, slot);
}
