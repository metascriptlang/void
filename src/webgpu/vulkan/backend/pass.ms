import * as pass from "../pass";
import * as pipelines from "../pipeline";
import * as resources from "../resources";
import {
	GPUBuffer,
	GPUColor,
	GPUCommandEncoder,
	GPUExtent3D,
	GPUIndexFormat,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPURenderPipeline,
} from "../../types.ms";
import { natives, programs, ran, renderPasses } from "./device";
import { beginTimestamps, endTimestamps } from "./query";

export function beginRenderPass(
	encoder: GPUCommandEncoder,
	descriptor: GPURenderPassDescriptor,
	extent: GPUExtent3D,
): GPURenderPassEncoder {
	beginTimestamps(descriptor.timestampWrites);
	ran("beginRenderPass", pass.beginRenderPass(natives, renderPasses, descriptor, extent));
	pipelines.beginBindings(programs, false);
	return { id: 1 };
}

export function endPass(): void {
	pass.endRenderPass(renderPasses, programs.bound.drew);
	ran("endPass", resources.flushAhead(natives));
	endTimestamps();
	resources.settle(natives);
	ran("endPass", resources.passEnded(natives));
}

export function emptyPassWorked(): boolean { return renderPasses.workSpent; }

export function setPipeline(pipeline: GPURenderPipeline): void {
	pipelines.setPipeline(programs, pipeline.id);
}

export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	pipelines.setVertexBuffer(natives, slot, buffer, offset);
}

export function setIndexBuffer(buffer: GPUBuffer, format: GPUIndexFormat, offset: int64): void {
	pipelines.setIndexBuffer(natives, buffer, format, offset);
}

export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	pipelines.setScissorRect(natives.passTurn, x, y, width, height);
}

export function setViewport(
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
	pipelines.setViewport(natives.passTurn, x, y, width, height, minDepth, maxDepth);
}

export function setBlendConstant(color: GPUColor): void {
	pipelines.setBlendConstant(color);
}

export function setStencilReference(reference: uint32): void {
	pipelines.setStencilReference(reference);
}
