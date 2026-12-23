import {
	GPUBindGroup,
	GPUBuffer,
	GPUCommandEncoder,
	GPUComputePassDescriptor,
	GPUComputePassEncoder,
	GPUComputePipeline,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../types.ms";
import { slotOf } from "../pool.ms";
import { applyResources, applyUniforms, boundShader } from "./applyBindings";
import { bound, computeBound, resetComputeBound } from "./bound";
import { bufferName } from "./buffer";
import { cacheUseProgram } from "./cache";
import { deferGlErrorCheck } from "./errors";
import { closeMarks, openMarks } from "./passMarks";
import { shaders } from "./shader";
import {
	oglDispatchCompute,
	oglDispatchComputeIndirectUncached,
	oglMemoryBarrier,
} from "./glCalls";

const BARRIER_BETWEEN_DISPATCHES = 0x2068;
const BARRIER_ALL = -1;

export function beginComputePass(
	encoder: GPUCommandEncoder,
	descriptor: GPUComputePassDescriptor,
): GPUComputePassEncoder {
	resetComputeBound();
	openMarks(descriptor.label, descriptor.timestampWrites);
	return { id: 1 };
}

export function setComputePipeline(pipeline: GPUComputePipeline): void {
	computeBound.dirty = true;
	bound.uniformsDirty = true;
}

export function setComputeBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	if (index == GPU_UNIFORM_GROUP) { bound.uniformsDirty = true; }
	if (index == GPU_RESOURCE_GROUP) { computeBound.dirty = true; }
}

function applyCompute(): int32 {
	const s = boundShader();
	if (computeBound.pendingBarrier) {
		oglMemoryBarrier(BARRIER_BETWEEN_DISPATCHES);
		computeBound.pendingBarrier = false;
	}
	if (computeBound.dirty) {
		computeBound.dirty = false;
		cacheUseProgram(shaders[s].program);
		applyResources(shaders[s]);
	}
	if (bound.uniformsDirty) { applyUniforms(shaders[s]); }
	return s;
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	const s = applyCompute();
	oglDispatchCompute(x, y, z);
	if (shaders[s].writes) { computeBound.pendingBarrier = true; }
	deferGlErrorCheck("dispatchWorkgroups", null);
}

export function dispatchWorkgroupsIndirect(buffer: GPUBuffer, offset: int64): void {
	const b = slotOf(buffer.id);
	const s = applyCompute();
	oglDispatchComputeIndirectUncached(bufferName(b), offset);
	if (shaders[s].writes) { computeBound.pendingBarrier = true; }
	deferGlErrorCheck("dispatchWorkgroupsIndirect", null);
}

export function endComputePass(): void {
	if (computeBound.pendingBarrier) { oglMemoryBarrier(BARRIER_ALL); }
	closeMarks();
	resetComputeBound();
}
