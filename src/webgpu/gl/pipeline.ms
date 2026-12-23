import {
	GPUBlendComponent,
	GPUComputePipelineDescriptor,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUVertexAttribute,
	GPUVertexBufferLayout,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
} from "../types.ms";
import { pipelineRecords, put, shaderRecords, slotIndex, vacate } from "../pool.ms";
import {
	checkedComputeModule,
	checkedRenderModule,
	colorWriteBits,
	stencil8Mask,
} from "../validate.ms";
import { BlendState, defaultBlend } from "./blend";
import { bound } from "./bound";
import { GL_ALWAYS, GL_LINE_STRIP, GL_TRIANGLE_STRIP } from "./constants";
import { maxVertexAttributes } from "./context";
import {
	StencilFace,
	blendFactor,
	blendOperation,
	compareFunction,
	cullFace,
	destinationFactor,
	formatInfo,
	frontFace,
	primitiveMode,
	stencilFace,
	vertexFormatInfo,
} from "./conv";
import { checkTargetsAlike, checkUnclippedDepth } from "./profile";
import { finishProgram, shaders } from "./shader";
import { ShaderSlot, attributeLocation } from "./shaderSlot";
import { askStarted, startedWaits } from "./startedPrograms";
import { stop, stopOnMember } from "./stop";

export struct VertexAttribute {
	enabled: boolean;
	bufferSlot: int32;
	divisor: int32;
	stride: int32;
	offset: int32;
	size: int32;
	attributeType: int32;
	normalized: int32;
	integer: boolean;
}

export struct PipelineSlot {
	shader: uint32;
	attributes: VertexAttribute[16];
	instanced: boolean;
	depthCompare: int32;
	depthWrite: boolean;
	depthBias: int32;
	depthSlope: float64;
	unclippedDepth: boolean;
	wireframe: boolean;
	stencil: boolean;
	stencilReadMask: int32;
	stencilWriteMask: int32;
	stencilFront: StencilFace;
	stencilBack: StencilFace;
	colorCount: int32;
	blends: BlendState[4];
	writeMasks: int32[4];
	primitive: int32;
	stripRestart: boolean;
	cullFace: int32;
	frontFace: int32;
	sampleCount: int32;
}

export let pipelines: Vec<PipelineSlot> = [{}];

// Only the program takes time here, and createShaderModule started it.
export function askRenderPipeline(descriptor: GPURenderPipelineDescriptor): int32 {
	return askStarted(descriptor.vertex.module.id);
}

export function startAskedPipelines(): void {}

export function renderPipelineWaits(ticket: int32): boolean { return startedWaits(ticket); }

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.vertex.module.id);
	checkedRenderModule(shaders[s].compute);
	finishProgram(descriptor.vertex.module.id);
	let slot: PipelineSlot = { shader: descriptor.vertex.module.id };
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) { slot.blends[i] = defaultBlend(); }
	describeAttributes(descriptor, shaders[s], slot);
	describePrimitive(descriptor, slot);
	slot.unclippedDepth = descriptor.primitive.unclippedDepth;
	checkUnclippedDepth(slot.unclippedDepth);
	slot.wireframe = descriptor.primitive.polygonMode == "line";
	describeDepthStencil(descriptor, slot);
	describeBlend(descriptor, slot);
	slot.cullFace = cullFace(descriptor.primitive.cullMode ?? "none");
	slot.frontFace = frontFace(descriptor.primitive.frontFace ?? "ccw");
	slot.sampleCount = descriptor.multisample.count;
	put(pipelines, id, slot);
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	const s = shaderRecords.slotIndex(descriptor.compute.module.id);
	const entry = descriptor.compute.entryPoint == "" ? "main" : descriptor.compute.entryPoint;
	checkedComputeModule(shaders[s].compute, entry, shaders[s].computeEntry);
	const slot: PipelineSlot = { shader: descriptor.compute.module.id };
	put(pipelines, id, slot);
}

function describePrimitive(descriptor: GPURenderPipelineDescriptor, ref slot: PipelineSlot): void {
	slot.primitive = primitiveMode(descriptor.primitive.topology);
	slot.stripRestart = slot.primitive == GL_LINE_STRIP || slot.primitive == GL_TRIANGLE_STRIP;
}

function describeDepthStencil(
	descriptor: GPURenderPipelineDescriptor,
	ref slot: PipelineSlot,
): void {
	const state = descriptor.depthStencil;
	const depthFormat = state.format;
	slot.depthCompare = GL_ALWAYS;
	if (depthFormat == null) { return; }
	const info = formatInfo(depthFormat, "depthStencil.format");
	if (!info.depth) { stopOnMember("depthStencil.format", depthFormat); }
	slot.depthWrite = state.depthWriteEnabled;
	slot.depthCompare = compareFunction(state.depthCompare, "depthStencil.depthCompare");
	if (state.depthBiasClamp != 0) {
		stop(
			"depthStencil.depthBiasClamp above 0 is not ported to gl: sokol_gfx documents the " +
				"clamp as meaningless on GL (glPolygonOffsetClamp is GL 4.6 only)",
		);
	}
	slot.depthBias = state.depthBias;
	slot.depthSlope = state.depthBiasSlopeScale;
	slot.stencil = info.stencil;
	slot.stencilReadMask = stencil8Mask(state.stencilReadMask);
	slot.stencilWriteMask = stencil8Mask(state.stencilWriteMask);
	slot.stencilFront = stencilFace(state.stencilFront, "depthStencil.stencilFront");
	slot.stencilBack = stencilFace(state.stencilBack, "depthStencil.stencilBack");
}

function describeAttributes(
	descriptor: GPURenderPipelineDescriptor,
	shader: ShaderSlot,
	ref slot: PipelineSlot,
): void {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const layout: Borrow<GPUVertexBufferLayout> = descriptor.vertex.buffers[b];
		const stepMode: string | null = layout.stepMode;
		if (stepMode != null && stepMode != "vertex" && stepMode != "instance") {
			stopOnMember("vertex.buffers stepMode", stepMode);
		}
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			if (layout.attributes[a].format == null) { continue; }
			if (layout.arrayStride <= 0) {
				stop(`vertex buffer ${b} has attributes and no arrayStride`);
			}
			const location = shader.attributeLocation(layout.attributes[a].shaderLocation);
			if (location !== null) { slot.addAttribute(location, b, layout, layout.attributes[a]); }
		}
	}
}

function addAttribute(
	this ref slot: PipelineSlot,
	location: int32,
	bufferSlot: int32,
	layout: GPUVertexBufferLayout,
	attribute: GPUVertexAttribute,
): void {
	if (location < 0 || location >= maxVertexAttributes) {
		stop(
			`vertex attribute at location ${location} is outside the ${maxVertexAttributes} GL ` +
				"attributes",
		);
	}
	if (slot.attributes[location].enabled) {
		stop(`two vertex attributes feed GL location ${location}`);
	}
	const format = vertexFormatInfo(attribute.format ?? "");
	const instanced = layout.stepMode == "instance";
	slot.attributes[location] = {
		enabled: true,
		bufferSlot: bufferSlot,
		divisor: instanced ? 1 : 0,
		stride: layout.arrayStride,
		offset: attribute.offset,
		size: format.components,
		attributeType: format.componentType,
		normalized: format.normalized,
		integer: format.integer,
	};
	if (instanced) { slot.instanced = true; }
}

function describeBlend(descriptor: GPURenderPipelineDescriptor, ref slot: PipelineSlot): void {
	let first: int32 | null = null;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (format == null) { continue; }
		const info = formatInfo(format, `fragment.targets[${i}].format`);
		const writeMask = descriptor.fragment.targets[i].writeMask;
		slot.writeMasks[i] = colorWriteBits(writeMask);
		slot.colorCount = i + 1;
		const color: GPUBlendComponent = descriptor.fragment.targets[i].blend.color;
		const alpha: GPUBlendComponent = descriptor.fragment.targets[i].blend.alpha;
		const enabled = descriptor.fragment.targets[i].blendEnabled;
		if (enabled && info.integer) {
			stop(`fragment.targets[${i}] blends ${format}, an integer format`);
		}
		slot.blends[i] = {
			enabled: enabled,
			sourceColor: blendFactor(color.srcFactor, "blend.color.srcFactor"),
			destinationColor: destinationFactor(color.dstFactor, "blend.color.dstFactor"),
			operationColor: blendOperation(color.operation ?? "", "blend.color.operation"),
			sourceAlpha: blendFactor(alpha.srcFactor, "blend.alpha.srcFactor"),
			destinationAlpha: destinationFactor(alpha.dstFactor, "blend.alpha.dstFactor"),
			operationAlpha: blendOperation(alpha.operation ?? "", "blend.alpha.operation"),
		};
		if (first === null) {
			first = i;
		} else {
			checkTargetsAlike(
				i,
				first,
				slot.writeMasks[i] == slot.writeMasks[first],
				slot.blends[i] == slot.blends[first],
			);
		}
	}
}

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	const index = pipelineRecords.slotIndex(pipeline.id);
	if (bound.appliedPipeline == pipeline.id) { bound.appliedPipeline = 0; }
	vacate(pipelines, pipeline.id);
}
