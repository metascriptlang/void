import {
	GPUColorWrite,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
} from "../types/constants.ms";
import {
	GPUPrimitiveState,
	GPURenderPipelineDescriptor,
	GPUVertexBufferLayout,
} from "../types/descriptors.ms";
import { has } from "../types/deviceInfo.ms";
import { isIntegerFormat, vertexFormatBaseType, vertexFormatSize } from "../types/formats.ms";
import { refuse } from "../types/stop.ms";
import { shaderRecords } from "../pool.ms";
import { record } from "../pool/handles.ms";
import { ShaderRecord, VertexBufferRecord } from "../pool/records.ms";
import { cachedFeatures } from "./deviceFacts.ms";

export function vertexBufferRecordOf(layout: GPUVertexBufferLayout): VertexBufferRecord {
	let lastStride = 0;
	for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
		const format = layout.attributes[a].format;
		if (format == null) { continue; }
		const end = layout.attributes[a].offset + vertexFormatSize(format);
		if (end > lastStride) { lastStride = end; }
	}
	return {
		stride: layout.arrayStride,
		lastStride: lastStride,
		instance: layout.stepMode == "instance",
	};
}

export function vertexSlotsOf(descriptor: GPURenderPipelineDescriptor): int32 {
	let slots = 0;
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		if (descriptor.vertex.buffers[b].arrayStride != 0) { slots |= 1 << b; }
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			if (descriptor.vertex.buffers[b].attributes[a].format != null) { slots |= 1 << b; }
		}
	}
	return slots;
}

export function isStripTopology(topology: string | null): boolean {
	return topology == "line-strip" || topology == "triangle-strip";
}

// createRenderPipeline: unclippedDepth is valid only on a device with "depth-clip-control".
export function unclippedDepthRefusal(
	primitive: GPUPrimitiveState,
	depthClipControl: boolean,
): string {
	if (primitive.unclippedDepth && !depthClipControl) {
		return "primitive.unclippedDepth needs the 'depth-clip-control' feature, which this " +
			"device does not have";
	}
	return "";
}

// createRenderPipeline: polygonMode "line" is valid only on a device with "polygon-mode-line".
export function polygonModeRefusal(primitive: GPUPrimitiveState, polygonModeLine: boolean): string {
	const mode: string = primitive.polygonMode ?? "fill";
	if (mode != "fill" && mode != "line") {
		return `primitive.polygonMode '${mode}' is not supported`;
	}
	if (mode == "line" && !polygonModeLine) {
		return "primitive.polygonMode 'line' needs the 'polygon-mode-line' feature, which this " +
			"device does not have";
	}
	return "";
}

export function primitiveRefusal(primitive: GPUPrimitiveState): string {
	const format = primitive.stripIndexFormat;
	if (format != null && !isStripTopology(primitive.topology)) {
		return `primitive.stripIndexFormat '${format}' needs a strip topology`;
	}
	return "";
}

export function resolvedRenderPipeline(
	descriptor: GPURenderPipelineDescriptor,
): GPURenderPipelineDescriptor {
	let resolved = descriptor;
	if (resolved.multisample.count == 0) { resolved.multisample.count = 1; }
	return resolved;
}

export function stencilMask(mask: uint32 | null): uint32 { return mask ?? 0xFFFFFFFF; }
export function colorWriteBits(mask: int32 | null): int32 {
	return mask ?? GPUColorWrite.ALL as int32;
}
export function stencil8Mask(mask: uint32 | null): int32 {
	return (stencilMask(mask) & 0xFF) as int32;
}

// A depth bias only offsets triangles, and its slope and clamp are finite numbers (Dawn
// RenderPipeline.cpp:342-343, :390-400).
export function depthBiasRefusal(descriptor: GPURenderPipelineDescriptor): string {
	const depth = descriptor.depthStencil;
	if (!Number.isFinite(depth.depthBiasSlopeScale)) {
		return `depthStencil.depthBiasSlopeScale ${depth.depthBiasSlopeScale} is not a finite ` +
			"number";
	}
	if (!Number.isFinite(depth.depthBiasClamp)) {
		return `depthStencil.depthBiasClamp ${depth.depthBiasClamp} is not a finite number`;
	}
	const biased = depth.depthBias != 0 ||
		depth.depthBiasSlopeScale != 0.0 ||
		depth.depthBiasClamp != 0.0;
	const topology = descriptor.primitive.topology;
	if (
		biased && (topology == "point-list" || topology == "line-list" || topology == "line-strip")
	) {
		return `a depth bias on primitive.topology '${topology}': only triangles take one`;
	}
	return "";
}

export function renderPipelineRefusal(descriptor: GPURenderPipelineDescriptor): string {
	if (descriptor.fragment.module.id != descriptor.vertex.module.id) {
		return "vertex and fragment stages come from one GPUShaderModule in Void";
	}
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (
			descriptor.fragment.targets[i].blendEnabled && format != null && isIntegerFormat(format)
		) {
			return `fragment.targets[${i}] blends ${format}, an integer format`;
		}
	}
	const bias = depthBiasRefusal(descriptor);
	if (bias != "") { return bias; }
	const clip = unclippedDepthRefusal(
		descriptor.primitive,
		cachedFeatures().has("depth-clip-control"),
	);
	if (clip != "") { return clip; }
	const polygon = polygonModeRefusal(
		descriptor.primitive,
		cachedFeatures().has("polygon-mode-line"),
	);
	if (polygon != "") { return polygon; }
	return primitiveRefusal(descriptor.primitive);
}

// A backend passes whether its module holds compute code: the module record is the backend's own.
export function renderModuleRefusal(moduleIsCompute: boolean): string {
	return moduleIsCompute ? "a compute GPUShaderModule cannot make a GPURenderPipeline" : "";
}

export function computeModuleRefusal(
	moduleIsCompute: boolean,
	entry: string,
	moduleEntry: string,
): string {
	if (!moduleIsCompute) {
		return "createComputePipeline needs a GPUShaderModule made with computeCode";
	}
	if (entry != moduleEntry) {
		return `compute.entryPoint '${entry}' differs from the module's computeEntryPoint ` +
			`'${moduleEntry}'`;
	}
	return "";
}

export function computePipelineRefusal(pipeline: uint32, isCompute: boolean): string {
	return isCompute ? "" : `GPUPipeline ${pipeline} is not a compute pipeline`;
}

export function renderPassPipelineRefusal(pipeline: uint32, isCompute: boolean): string {
	return isCompute
		? `GPUPipeline ${pipeline} is a compute pipeline: setPipeline on a render pass takes a ` +
			"render pipeline"
		: "";
}

export function checkedRenderPipeline(descriptor: GPURenderPipelineDescriptor): void {
	refuse(renderPipelineRefusal(descriptor));
	refuse(vertexInputRefusal(descriptor, shaderRecords.record(descriptor.vertex.module.id)));
}

// WebGPU createRenderPipeline: an attribute's format feeds the vertex input at its shaderLocation
// only when the format's base type is the input's scalar type, so a float input never reads uint
// bits.
export function vertexInputRefusal(
	descriptor: GPURenderPipelineDescriptor,
	shader: ShaderRecord,
): string {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const format = descriptor.vertex.buffers[b].attributes[a].format;
			if (format == null) { continue; }
			const location = descriptor.vertex.buffers[b].attributes[a].shaderLocation;
			for (let i = 0; i < GPU_MAX_VERTEX_ATTRIBUTES; i++) {
				const input = shader.attributes[i].baseType;
				if (input == null || shader.attributes[i].location != location) { continue; }
				const fed = vertexFormatBaseType(format);
				if (fed != input) {
					return `vertex.buffers[${b}].attributes[${a}] feeds ${format} (${fed}) to ` +
						`shader location ${location}, which the vertex stage reads as ${input}`;
				}
			}
		}
	}
	return "";
}
export function checkedRenderModule(moduleIsCompute: boolean): void {
	refuse(renderModuleRefusal(moduleIsCompute));
}
export function checkedComputeModule(
	moduleIsCompute: boolean,
	entry: string,
	moduleEntry: string,
): void {
	refuse(computeModuleRefusal(moduleIsCompute, entry, moduleEntry));
}
export function checkedComputePipeline(pipeline: uint32, isCompute: boolean): void {
	refuse(computePipelineRefusal(pipeline, isCompute));
}
export function checkedRenderPassPipeline(pipeline: uint32, isCompute: boolean): void {
	refuse(renderPassPipelineRefusal(pipeline, isCompute));
}
