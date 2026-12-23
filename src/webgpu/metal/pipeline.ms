import {
	GPUBlendComponent,
	GPUComputePipelineDescriptor,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUStencilFaceState,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	labelOf,
	labelText,
} from "../types.ms";
import { pipelineRecords, put, shaderRecords, slotIndex, vacate } from "../pool.ms";
import { checkedComputeModule, checkedRenderModule, stencilMask } from "../validate.ms";
import {
	MTLCompareFunction,
	MTLCullMode,
	MTLPixelFormat,
	MTLPrimitiveType,
	MTLWinding,
} from "./constants";
import {
	blendFactor,
	blendOperation,
	colorWriteMask,
	compareFunction,
	cullMode,
	destinationFactor,
	formatInfo,
	primitiveType,
	stencilOperation,
	vertexFormat,
	winding,
} from "./conv";
import { device } from "./device";
import { shaders } from "./shader";
import { stop, stopOnMember } from "./stop";
import {
	MtlComputePipelineImpl,
	MtlDepthStateImpl,
	MtlPipelineImpl,
	mtlComputeMaxThreads,
	mtlErrorLog,
	mtlNewComputePipeline,
	mtlNewDepthState,
	mtlNewPipeline,
	mtlPipelineAttribute,
	mtlPipelineColor,
	mtlPipelineLabel,
	mtlPipelineLayout,
	mtlPipelineReset,
	mtlReleaseComputePipeline,
	mtlReleaseDepthState,
	mtlReleasePipeline,
} from "./metal.h";

export const VERTEX_BUFFER_BASE = 23;

struct PipelineSlot {
	shader: uint32;
	state: Ptr<MtlPipelineImpl>;
	computeState: Ptr<MtlComputePipelineImpl>;
	compute: boolean;
	depth: Ptr<MtlDepthStateImpl>;
	cullMode: MTLCullMode;
	winding: MTLWinding;
	depthBias: float32;
	depthBiasSlope: float32;
	depthBiasClamp: float32;
	depthClamp: int32;
	wireframe: int32;
	primitive: MTLPrimitiveType;
	strides: int32[2];
}

export let pipelines: Vec<PipelineSlot> = [{}];

// Pipelines are made at createRenderPipeline here, so no draw waits for one.
export function askRenderPipeline(_descriptor: GPURenderPipelineDescriptor): int32 { return 0; }

export function startAskedPipelines(): void {}

export function renderPipelineWaits(_ticket: int32): boolean { return false; }

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.vertex.module.id);
	checkedRenderModule(shaders[s].compute != null);
	let slot: PipelineSlot = { shader: descriptor.vertex.module.id };
	mtlPipelineReset();
	mtlPipelineLabel(labelText(descriptor.label));
	describeVertexLayout(s, descriptor, slot);
	describeColorTargets(descriptor);
	const depthFormat = descriptor.depthStencil.format;
	let depthPixel = MTLPixelFormat.Invalid;
	let stencilPixel = MTLPixelFormat.Invalid;
	if (depthFormat != null) {
		const info = formatInfo(depthFormat, "depthStencil.format");
		if (!info.depth) { stopOnMember("depthStencil.format", depthFormat); }
		depthPixel = info.pixel;
		if (info.stencil) { stencilPixel = info.pixel; }
	}
	const sampleCount = descriptor.multisample.count;
	slot.state = mtlNewPipeline(device, shaders[s].vertex, shaders[s].fragment, depthPixel as int32, stencilPixel as int32, sampleCount);
	if (slot.state == null) {
		const log: string = mtlErrorLog() as string;
		stop(`newRenderPipelineStateWithDescriptor failed for ${labelOf(descriptor.label)}:\n${log}`);
	}
	const stencil = stencilPixel != MTLPixelFormat.Invalid;
	const front: GPUStencilFaceState = descriptor.depthStencil.stencilFront;
	const back: GPUStencilFaceState = descriptor.depthStencil.stencilBack;
	const readMask = stencilMask(descriptor.depthStencil.stencilReadMask);
	const writeMask = stencilMask(descriptor.depthStencil.stencilWriteMask);
	slot.depth = mtlNewDepthState(
		device,
		(depthFormat == null ? MTLCompareFunction.Always : compareFunction(descriptor.depthStencil.depthCompare, "depthStencil.depthCompare")) as int32,
		depthFormat != null && descriptor.depthStencil.depthWriteEnabled ? 1 : 0,
		stencil ? 1 : 0,
		readMask,
		writeMask,
		stencilOperation(front.failOp ?? "", "depthStencil.stencilFront.failOp") as int32,
		stencilOperation(front.depthFailOp ?? "", "depthStencil.stencilFront.depthFailOp") as int32,
		stencilOperation(front.passOp ?? "", "depthStencil.stencilFront.passOp") as int32,
		compareFunction(front.compare, "depthStencil.stencilFront.compare") as int32,
		stencilOperation(back.failOp ?? "", "depthStencil.stencilBack.failOp") as int32,
		stencilOperation(back.depthFailOp ?? "", "depthStencil.stencilBack.depthFailOp") as int32,
		stencilOperation(back.passOp ?? "", "depthStencil.stencilBack.passOp") as int32,
		compareFunction(back.compare, "depthStencil.stencilBack.compare") as int32,
	);
	if (slot.depth == null) { stop(`newDepthStencilStateWithDescriptor failed for ${labelOf(descriptor.label)}`); }
	slot.depthBias = descriptor.depthStencil.depthBias as float32;
	slot.depthBiasSlope = descriptor.depthStencil.depthBiasSlopeScale;
	slot.depthBiasClamp = descriptor.depthStencil.depthBiasClamp;
	slot.primitive = primitiveType(descriptor.primitive.topology);
	slot.cullMode = cullMode(descriptor.primitive.cullMode ?? "none");
	slot.winding = winding(descriptor.primitive.frontFace ?? "ccw");
	slot.depthClamp = descriptor.primitive.unclippedDepth ? 1 : 0;
	slot.wireframe = descriptor.primitive.polygonMode == "line" ? 1 : 0;
	put(pipelines, id, slot);
}

function checkAttribute(shader: int32, location: int32): void {
	for (let i = 0; i < GPU_MAX_VERTEX_ATTRIBUTES; i++) {
		if (shaders[shader].attributes[i].location == location) { return; }
	}
	stopOnMember("vertex attribute shaderLocation (absent from the shader reflection)", `${location}`);
}

function describeVertexLayout(shader: int32, descriptor: GPURenderPipelineDescriptor, ref slot: PipelineSlot): void {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const stepMode: string | null = descriptor.vertex.buffers[b].stepMode;
		if (stepMode != null && stepMode != "vertex" && stepMode != "instance") {
			stopOnMember("vertex.buffers stepMode", stepMode);
		}
		let used = false;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const format = descriptor.vertex.buffers[b].attributes[a].format;
			if (format == null) { continue; }
			const location = descriptor.vertex.buffers[b].attributes[a].shaderLocation;
			checkAttribute(shader, location);
			mtlPipelineAttribute(location, vertexFormat(format) as int32, descriptor.vertex.buffers[b].attributes[a].offset, VERTEX_BUFFER_BASE + b);
			used = true;
		}
		const stride = descriptor.vertex.buffers[b].arrayStride;
		if (used || stride != 0) {
			if (stride <= 0) { stop(`vertex.buffers[${b}] has attributes and no arrayStride`); }
			mtlPipelineLayout(VERTEX_BUFFER_BASE + b, stride, stepMode == "instance" ? 1 : 0);
			slot.strides[b] = stride;
		}
	}
}

function describeColorTargets(descriptor: GPURenderPipelineDescriptor): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (format == null) { continue; }
		const info = formatInfo(format, `fragment.targets[${i}].format`);
		const color: GPUBlendComponent = descriptor.fragment.targets[i].blend.color;
		const alpha: GPUBlendComponent = descriptor.fragment.targets[i].blend.alpha;
		mtlPipelineColor(
			i,
			info.pixel as int32,
			descriptor.fragment.targets[i].blendEnabled ? 1 : 0,
			blendFactor(color.srcFactor, "blend.color.srcFactor") as int32,
			destinationFactor(color.dstFactor, "blend.color.dstFactor") as int32,
			blendOperation(color.operation ?? "", "blend.color.operation") as int32,
			blendFactor(alpha.srcFactor, "blend.alpha.srcFactor") as int32,
			destinationFactor(alpha.dstFactor, "blend.alpha.dstFactor") as int32,
			blendOperation(alpha.operation ?? "", "blend.alpha.operation") as int32,
			colorWriteMask(descriptor.fragment.targets[i].writeMask),
		);
	}
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.compute.module.id);
	const entry = descriptor.compute.entryPoint == "" ? "_main" : descriptor.compute.entryPoint;
	checkedComputeModule(shaders[s].compute != null, entry, shaders[s].computeEntry);
	const state = mtlNewComputePipeline(device, shaders[s].compute, labelText(descriptor.label));
	if (state == null) {
		const log: string = mtlErrorLog() as string;
		stop(`newComputePipelineStateWithDescriptor failed for ${labelOf(descriptor.label)}:\n${log}`);
	}
	const size: int32[3] = shaders[s].workgroup;
	const invocations = mtlComputeMaxThreads(state);
	if (size[0] * size[1] * size[2] > invocations) {
		stop(`workgroupSize ${size[0]}x${size[1]}x${size[2]} is over the ${invocations} invocations this compute pipeline can run`);
	}
	const slot: PipelineSlot = { shader: descriptor.compute.module.id, compute: true, computeState: state };
	put(pipelines, id, slot);
}

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	const index = pipelineRecords.slotIndex(pipeline.id);
	if (pipelines[index].compute) {
		mtlReleaseComputePipeline(pipelines[index].computeState);
	} else {
		mtlReleasePipeline(pipelines[index].state);
		mtlReleaseDepthState(pipelines[index].depth);
	}
	vacate(pipelines, pipeline.id);
}
