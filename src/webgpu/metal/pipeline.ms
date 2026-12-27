import {
	DEFAULT_BLEND_OPERATION,
	DEFAULT_COMPARE,
	DEFAULT_CULL_MODE,
	DEFAULT_DESTINATION_FACTOR,
	DEFAULT_FRONT_FACE,
	DEFAULT_SOURCE_FACTOR,
	DEFAULT_STENCIL_OPERATION,
	DEFAULT_TOPOLOGY,
	GPUBlendComponent,
	GPUColorTargetState,
	GPUComputePipelineDescriptor,
	GPUDepthStencilState,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUStencilFaceState,
	GPUVertexAttribute,
	GPUVertexBufferLayout,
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
	formatInfo,
	primitiveType,
	stencilOperation,
	vertexFormat,
	winding,
} from "./conv";
import { device } from "./device";
import { shaders } from "./shader";
import { stop, stopOnMember, stopWithLog } from "./stop";
import {
	MtlComputePipelineImpl,
	MtlDepthStateImpl,
	MtlPipelineImpl,
	mtlAskPipeline,
	mtlComputeMaxThreads,
	mtlNewComputePipeline,
	mtlNewDepthState,
	mtlNewPipeline,
	mtlGiveUpPipelines,
	mtlPipelineAsked,
	mtlTakePipeline,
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

export struct PipelineSlot {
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
	depthClamp: boolean;
	wireframe: boolean;
	primitive: MTLPrimitiveType;
	strides: int32[2];
}

export let pipelines: Vec<PipelineSlot> = [{}];

struct DepthPixels {
	depth: MTLPixelFormat;
	stencil: MTLPixelFormat;
}

function depthPixelsOf(descriptor: GPURenderPipelineDescriptor): DepthPixels {
	const depthFormat = descriptor.depthStencil.format;
	if (depthFormat == null) { return { depth: MTLPixelFormat.Invalid, stencil: MTLPixelFormat.Invalid }; }
	const info = formatInfo(depthFormat);
	if (!info.depth) { stopOnMember("depthStencil.format", depthFormat); }
	return { depth: info.pixel, stencil: info.stencil ? info.pixel : MTLPixelFormat.Invalid };
}

// Fills metal.m's pipeline descriptor but for its functions and depth formats.
function describe(descriptor: GPURenderPipelineDescriptor, ref slot: PipelineSlot): void {
	mtlPipelineReset();
	mtlPipelineLabel(labelText(descriptor.label));
	describeVertexLayout(shaderRecords.slotIndex(descriptor.vertex.module.id), descriptor, slot);
	describeColorTargets(descriptor);
}

let issued: int32 = 0;

// Metal starts at once and answers on a thread of its own; createRenderPipeline then takes the state.
export function askRenderPipeline(descriptor: GPURenderPipelineDescriptor): int32 {
	const s = shaderRecords.slotIndex(descriptor.vertex.module.id);
	checkedRenderModule(shaders[s].compute != null);
	let slot: PipelineSlot = { shader: descriptor.vertex.module.id };
	describe(descriptor, slot);
	const pixels = depthPixelsOf(descriptor);
	issued++;
	mtlAskPipeline(
		device,
		shaders[s].vertex,
		shaders[s].fragment,
		pixels.depth as int32,
		pixels.stencil as int32,
		descriptor.multisample.count,
		issued,
	);
	return issued;
}

export function startAskedPipelines(): void {}

export function renderPipelineWaits(ticket: int32): boolean { return mtlPipelineAsked(ticket) == 0; }

export function giveUpPipelines(): void { mtlGiveUpPipelines(issued); }

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.vertex.module.id);
	checkedRenderModule(shaders[s].compute != null);
	let slot: PipelineSlot = { shader: descriptor.vertex.module.id };
	describe(descriptor, slot);
	const pixels = depthPixelsOf(descriptor);
	slot.state = mtlTakePipeline(descriptor.asked);
	if (slot.state == null) {
		slot.state = mtlNewPipeline(
			device,
			shaders[s].vertex,
			shaders[s].fragment,
			pixels.depth as int32,
			pixels.stencil as int32,
			descriptor.multisample.count,
		);
	}
	if (slot.state == null) {
		stopWithLog(`newRenderPipelineStateWithDescriptor failed for ${labelOf(descriptor.label)}`);
	}
	slot.depth = newDepthState(descriptor, pixels.stencil != MTLPixelFormat.Invalid);
	slot.depthBias = descriptor.depthStencil.depthBias as float32;
	slot.depthBiasSlope = descriptor.depthStencil.depthBiasSlopeScale;
	slot.depthBiasClamp = descriptor.depthStencil.depthBiasClamp;
	slot.primitive = primitiveType(descriptor.primitive.topology ?? DEFAULT_TOPOLOGY);
	slot.cullMode = cullMode(descriptor.primitive.cullMode ?? DEFAULT_CULL_MODE);
	slot.winding = winding(descriptor.primitive.frontFace ?? DEFAULT_FRONT_FACE);
	slot.depthClamp = descriptor.primitive.unclippedDepth;
	slot.wireframe = descriptor.primitive.polygonMode == "line";
	put(pipelines, id, slot);
}

function newDepthState(
	descriptor: GPURenderPipelineDescriptor,
	stencil: boolean,
): Ptr<MtlDepthStateImpl> {
	const state: Borrow<GPUDepthStencilState> = descriptor.depthStencil;
	const front: Borrow<GPUStencilFaceState> = state.stencilFront;
	const back: Borrow<GPUStencilFaceState> = state.stencilBack;
	const compare = state.format == null
		? MTLCompareFunction.Always
		: compareFunction(state.depthCompare ?? DEFAULT_COMPARE);
	const native = mtlNewDepthState(
		device,
		compare as int32,
		state.format != null && state.depthWriteEnabled ? 1 : 0,
		stencil ? 1 : 0,
		stencilMask(state.stencilReadMask),
		stencilMask(state.stencilWriteMask),
		stencilOperation(front.failOp ?? DEFAULT_STENCIL_OPERATION) as int32,
		stencilOperation(front.depthFailOp ?? DEFAULT_STENCIL_OPERATION) as int32,
		stencilOperation(front.passOp ?? DEFAULT_STENCIL_OPERATION) as int32,
		compareFunction(front.compare ?? DEFAULT_COMPARE) as int32,
		stencilOperation(back.failOp ?? DEFAULT_STENCIL_OPERATION) as int32,
		stencilOperation(back.depthFailOp ?? DEFAULT_STENCIL_OPERATION) as int32,
		stencilOperation(back.passOp ?? DEFAULT_STENCIL_OPERATION) as int32,
		compareFunction(back.compare ?? DEFAULT_COMPARE) as int32,
	);
	if (native == null) {
		stop(`newDepthStencilStateWithDescriptor failed for ${labelOf(descriptor.label)}`);
	}
	return native;
}

function checkAttribute(shader: int32, location: int32): void {
	for (let i = 0; i < GPU_MAX_VERTEX_ATTRIBUTES; i++) {
		if (shaders[shader].attributes[i].location == location) { return; }
	}
	stopOnMember(
		"vertex attribute shaderLocation (absent from the shader reflection)",
		`${location}`,
	);
}

function describeVertexLayout(
	shader: int32,
	descriptor: GPURenderPipelineDescriptor,
	ref slot: PipelineSlot,
): void {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const layout: Borrow<GPUVertexBufferLayout> = descriptor.vertex.buffers[b];
		const stepMode: string | null = layout.stepMode;
		if (stepMode != null && stepMode != "vertex" && stepMode != "instance") {
			stopOnMember("vertex.buffers stepMode", stepMode);
		}
		let used = false;
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const attribute: Borrow<GPUVertexAttribute> = layout.attributes[a];
			const format = attribute.format;
			if (format == null) { continue; }
			checkAttribute(shader, attribute.shaderLocation);
			mtlPipelineAttribute(
				attribute.shaderLocation,
				vertexFormat(format) as int32,
				attribute.offset,
				VERTEX_BUFFER_BASE + b,
			);
			used = true;
		}
		const stride = layout.arrayStride;
		if (used || stride != 0) {
			if (stride <= 0) { stop(`vertex.buffers[${b}] has attributes and no arrayStride`); }
			mtlPipelineLayout(VERTEX_BUFFER_BASE + b, stride, stepMode == "instance" ? 1 : 0);
			slot.strides[b] = stride;
		}
	}
}

function describeColorTargets(descriptor: GPURenderPipelineDescriptor): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const target: Borrow<GPUColorTargetState> = descriptor.fragment.targets[i];
		const format = target.format;
		if (format == null) { continue; }
		const info = formatInfo(format);
		const color: Borrow<GPUBlendComponent> = target.blend.color;
		const alpha: Borrow<GPUBlendComponent> = target.blend.alpha;
		mtlPipelineColor(
			i,
			info.pixel as int32,
			target.blendEnabled ? 1 : 0,
			blendFactor(color.srcFactor ?? DEFAULT_SOURCE_FACTOR) as int32,
			blendFactor(color.dstFactor ?? DEFAULT_DESTINATION_FACTOR) as int32,
			blendOperation(color.operation ?? DEFAULT_BLEND_OPERATION) as int32,
			blendFactor(alpha.srcFactor ?? DEFAULT_SOURCE_FACTOR) as int32,
			blendFactor(alpha.dstFactor ?? DEFAULT_DESTINATION_FACTOR) as int32,
			blendOperation(alpha.operation ?? DEFAULT_BLEND_OPERATION) as int32,
			colorWriteMask(target.writeMask),
		);
	}
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.compute.module.id);
	const entry = descriptor.compute.entryPoint == "" ? "_main" : descriptor.compute.entryPoint;
	checkedComputeModule(shaders[s].compute != null, entry, shaders[s].computeEntry);
	const state = mtlNewComputePipeline(device, shaders[s].compute, labelText(descriptor.label));
	if (state == null) {
		stopWithLog(
			`newComputePipelineStateWithDescriptor failed for ${labelOf(descriptor.label)}`,
		);
	}
	const size: int32[3] = shaders[s].workgroup;
	const invocations = mtlComputeMaxThreads(state);
	if (size[0] * size[1] * size[2] > invocations) {
		stop(
			`workgroupSize ${size[0]}x${size[1]}x${size[2]} is over the ${invocations} ` +
				"invocations this compute pipeline can run",
		);
	}
	const slot: PipelineSlot = {
		shader: descriptor.compute.module.id,
		compute: true,
		computeState: state,
	};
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
