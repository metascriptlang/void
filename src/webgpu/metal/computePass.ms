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
	Stage,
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

export function beginComputePass(
	passEncoder: GPUCommandEncoder,
	descriptor: GPUComputePassDescriptor,
): GPUComputePassEncoder {
	if (descriptor.timestampWrites.querySet.id != 0) {
		stop(
			"GPUComputePassDescriptor.timestampWrites is not ported to metal: a compute pass's " +
				"counter sample is not written before a resolve that follows it in the same " +
				"command buffer",
		);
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

export function setComputeBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	computeStale = true;
}

function applyCompute(): int32 {
	const p = slotOf(boundFacts.pipeline);
	const s = shaderRecords.slotIndex(pipelines[p].shader);
	if (!computeStale) { return s; }
	computeStale = false;
	mtlComputeSetPipeline(computeEncoder, pipelines[p].computeState);
	if (shaders[s].uniformCount > 0) {
		const group = boundFacts.bindGroups[GPU_UNIFORM_GROUP];
		applyComputeUniforms(s, bindGroupRecords.slotIndex(group));
	}
	if (shaders[s].resourceCount > 0) {
		const group = boundFacts.bindGroups[GPU_RESOURCE_GROUP];
		applyComputeResources(s, bindGroupRecords.slotIndex(group));
	}
	return s;
}

function applyComputeUniforms(s: int32, g: int32): void {
	for (let u = 0; u < shaders[s].uniformCount; u++) {
		const e = entryOf(bindGroups[g], shaders[s].uniforms[u].binding);
		const entry = bindGroups[g].entries[e];
		const dynamicOffset = boundFacts.dynamicOffsets[bindGroupRecords.slots[g].dynamicIndex[e]];
		const offset = (dynamicOffset as int64) + entry.offset;
		const b = bufferRecords.slotIndex(entry.buffer.id);
		bindBuffer(Stage.Compute, liveBuffer(b), offset, shaders[s].uniforms[u].nativeSlot);
	}
}

function applyComputeResources(s: int32, g: int32): void {
	let lengths = false;
	for (let r = 0; r < shaders[s].resourceCount; r++) {
		const binding = shaders[s].resources[r];
		const entry = bindGroups[g].entries[entryOf(bindGroups[g], binding.binding)];
		match (binding.kind) {
			BindingKind.Texture | BindingKind.StorageTexture => {
				const texture = viewNative(viewRecords.slotIndex(entry.textureView.id));
				bindTexture(Stage.Compute, texture, binding.nativeSlot);
			},
			BindingKind.StorageBuffer => {
				const b = bufferRecords.slotIndex(entry.buffer.id);
				const bytes = entryBytes(entry, bufferRecords.slots[b].size);
				bindBuffer(Stage.Compute, liveBuffer(b), entry.offset, binding.nativeSlot);
				noteLength(Stage.Compute, binding.nativeSlot, bytes);
				lengths = true;
			},
			BindingKind.Sampler => {
				const sampler = samplers[samplerRecords.slotIndex(entry.sampler.id)].native;
				bindSampler(Stage.Compute, sampler, binding.nativeSlot);
			},
			BindingKind.Uniform => { unreachable; },
		}
	}
	if (lengths) { pushLengths(Stage.Compute); }
}

// A pass's dispatches run side by side, but for one that reads what an earlier one wrote, or writes
// what it read or wrote: that one waits for all before it, as WebGPU orders a dispatch's usage
// scope.
function waitForEarlier(s: int32, indirect: int32 | null): void {
	let waits = indirect !== null && buffers[indirect].turns.meets(false);
	const g = shaders[s].resourceCount > 0
		? bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP])
		: 0;
	for (let r = 0; r < shaders[s].resourceCount; r++) {
		const binding = shaders[s].resources[r];
		if (binding.kind == BindingKind.Sampler) { continue; }
		const e = entryOf(bindGroups[g], binding.binding);
		const met = meetsEarlier(binding, bindGroups[g].entries[e]);
		waits = waits || met;
	}
	if (waits) {
		mtlComputeBarrier(computeEncoder);
		settleTurns();
	}
	nextTurn();
}

function meetsEarlier(binding: NativeBinding, entry: GPUBindGroupEntry): boolean {
	if (binding.kind == BindingKind.StorageBuffer) {
		const b = bufferRecords.slotIndex(entry.buffer.id);
		return buffers[b].turns.meets(binding.writable);
	}
	const view = viewRecords.slotIndex(entry.textureView.id);
	const texture = textureRecords.slotIndex(viewRecords.slots[view].texture);
	return textures[texture].turns.meets(binding.writable);
}

export function dispatchWorkgroups(x: int32, y: int32, z: int32): void {
	const s = applyCompute();
	if (x == 0 || y == 0 || z == 0) { return; }
	waitForEarlier(s, null);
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
