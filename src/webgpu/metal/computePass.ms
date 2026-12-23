import {
	BindingKind,
	GPUBindGroup,
	GPUBindGroupEntry,
	GPUBuffer,
	GPUCommandEncoder,
	GPUComputePassDescriptor,
	GPUComputePassEncoder,
	GPUComputePipeline,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../types.ms";
import {
	bindGroupRecords,
	bufferRecords,
	samplerRecords,
	shaderRecords,
	slotIndex,
	slotOf,
	textureRecords,
	viewRecords,
} from "../pool.ms";
import { boundFacts, entryBytes, entryOf } from "../validate.ms";
import { bindGroups } from "./bindGroup";
import { buffers, liveBuffer } from "./buffer";
import { meets, nextTurn, settleTurns } from "./dispatchTurns";
import { beginFrame, closeComputeEncoder, computeEncoder, openComputeEncoder } from "./frame";
import { pipelines } from "./pipeline";
import { samplers } from "./sampler";
import { NativeBinding, shaders } from "./shader";
import {
	STAGE_COMPUTE,
	bindBuffer,
	bindSampler,
	bindTexture,
	clearBinds,
	noteLength,
	pushLengths,
} from "./stageBinds";
import { stop } from "./stop";
import { textures, viewNative } from "./texture";
import {
	mtlComputeBarrier,
	mtlComputeSetPipeline,
	mtlDispatch,
	mtlDispatchIndirect,
} from "./metal.h";

let computeStale = false;

export function beginComputePass(passEncoder: GPUCommandEncoder, descriptor: GPUComputePassDescriptor): GPUComputePassEncoder {
	if (descriptor.timestampWrites.querySet.id != 0) {
		stop("GPUComputePassDescriptor.timestampWrites is not ported to metal: a compute pass's counter sample is not written before a resolve that follows it in the same command buffer");
	}
	beginFrame();
	openComputeEncoder(descriptor.label);
	computeStale = false;
	settleTurns();
	clearBinds();
	return { id: 1 };
}

export function setComputePipeline(pipeline: GPUComputePipeline): void {
	computeStale = true;
}

export function setComputeBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	computeStale = true;
}

function applyCompute(): int32 {
	const p = slotOf(boundFacts.pipeline);
	const s = shaderRecords.slotIndex(pipelines[p].shader);
	if (computeStale) {
		computeStale = false;
		mtlComputeSetPipeline(computeEncoder, pipelines[p].computeState);
		if (shaders[s].uniformCount > 0) {
			applyComputeUniforms(s, bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_UNIFORM_GROUP]));
		}
		if (shaders[s].resourceCount > 0) {
			applyComputeResources(s, bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]));
		}
	}
	return s;
}

function applyComputeUniforms(s: int32, g: int32): void {
	for (let u = 0; u < shaders[s].uniformCount; u++) {
		const e = entryOf(bindGroups[g], shaders[s].uniforms[u].binding);
		const offset = (boundFacts.dynamicOffsets[bindGroupRecords.slots[g].dynamicIndex[e]] as int64) + bindGroups[g].entries[e].offset;
		const b = bufferRecords.slotIndex(bindGroups[g].entries[e].buffer.id);
		bindBuffer(STAGE_COMPUTE, buffers[b].natives[buffers[b].active], offset, shaders[s].uniforms[u].nativeSlot);
	}
}

function applyComputeResources(s: int32, g: int32): void {
	let lengths = false;
	for (let r = 0; r < shaders[s].resourceCount; r++) {
		const binding: NativeBinding = shaders[s].resources[r];
		const entry: GPUBindGroupEntry = bindGroups[g].entries[entryOf(bindGroups[g], binding.binding)];
		if (binding.kind == BindingKind.Sampler) {
			bindSampler(STAGE_COMPUTE, samplers[samplerRecords.slotIndex(entry.sampler.id)].native, binding.nativeSlot);
		} else if (binding.kind == BindingKind.StorageBuffer) {
			const b = bufferRecords.slotIndex(entry.buffer.id);
			bindBuffer(STAGE_COMPUTE, liveBuffer(b), entry.offset, binding.nativeSlot);
			noteLength(STAGE_COMPUTE, binding.nativeSlot, entryBytes(entry, bufferRecords.slots[b].size));
			lengths = true;
		} else {
			bindTexture(STAGE_COMPUTE, viewNative(viewRecords.slotIndex(entry.textureView.id)), binding.nativeSlot);
		}
	}
	if (lengths) { pushLengths(STAGE_COMPUTE); }
}

// A pass's dispatches run side by side, but for one that reads what an earlier one wrote, or writes what
// it read or wrote: that one waits for all before it, as WebGPU orders a dispatch's usage scope.
function waitForEarlier(s: int32, indirect: int32): void {
	let waits = indirect >= 0 && meets(buffers[indirect].turns, false);
	const g = shaders[s].resourceCount > 0 ? bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]) : 0;
	for (let r = 0; r < shaders[s].resourceCount; r++) {
		const binding = shaders[s].resources[r];
		if (binding.kind == BindingKind.Sampler) { continue; }
		const entry = bindGroups[g].entries[entryOf(bindGroups[g], binding.binding)];
		const met = binding.kind == BindingKind.StorageBuffer ?
			meets(buffers[bufferRecords.slotIndex(entry.buffer.id)].turns, binding.writable) :
			meets(textures[textureRecords.slotIndex(viewRecords.slots[viewRecords.slotIndex(entry.textureView.id)].texture)].turns, binding.writable);
		waits = waits || met;
	}
	if (waits) {
		mtlComputeBarrier(computeEncoder);
		settleTurns();
	}
	nextTurn();
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	const s = applyCompute();
	if (x == 0 || y == 0 || z == 0) { return; }
	waitForEarlier(s, -1);
	const size: int32[3] = shaders[s].workgroup;
	mtlDispatch(computeEncoder, x, y, z, size[0], size[1], size[2]);
}

export function dispatchWorkgroupsIndirect(buffer: GPUBuffer, offset: int64): void {
	const b = slotOf(buffer.id);
	const s = applyCompute();
	waitForEarlier(s, b);
	const size: int32[3] = shaders[s].workgroup;
	mtlDispatchIndirect(computeEncoder, liveBuffer(b), offset, size[0], size[1], size[2]);
}

export function endComputePass(): void { closeComputeEncoder(); }
