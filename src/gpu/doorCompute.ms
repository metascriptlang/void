// Compute on the door: a registered compute program runs on storage buffers inside a compute
// pass, the way a render program draws inside a render pass (doorGpu.ms). A program's pipeline is
// keyed by the program alone, as Heaps builds a compute shader's pipeline with no render state
// (h3d/impl/PipelineCache.hx setShader, DX12Driver.hx compileShader); a dispatch is
// Driver.computeDispatch (h3d/impl/Driver.hx).

import { stop } from "./stop";
import { Feature, requireFeature } from "./feature";
import {
	GPUBindGroup,
	GPUComputePassEncoder,
	GPUComputePipeline,
	GPUShaderBinding,
	GPUShaderModuleDescriptor,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	DUMMY_SAMPLER_BINDING,
} from "../webgpu/types.ms";
import "../webgpu/device.ms";
import { doorStorageGroup } from "./doorGpu/bindGroups";
import { DOOR_BUFFER_STORAGE, doorMakeBufferOf } from "./doorGpu/buffers";
import { doorContextGeneration, doorDevice } from "./doorGpu/device";
import { doorLingerComputePass, doorTakeLingeringComputePass, frameEncoder } from "./doorGpu/frame";
import {
	doorCloseComputePass,
	doorOpenComputePass,
	doorRequireComputePass,
} from "./doorGpu/openPass";
import {
	DOOR_SAMPLER_BINDING_BASE,
	DOOR_SAMPLER_SLOTS,
	DOOR_UNIFORM_SLOTS,
	DOOR_VIEW_SLOTS,
} from "./doorGpu/slots";
import {
	doorRetireUniformGroup,
	doorStageUniformsOf,
	doorUniformGroup,
	doorUniformGroupThisFrame,
	doorUniformRingId,
	doorUniformRingsMixed,
} from "./doorGpu/uniforms";
import {
	BufferId, ComputePipelineId, NO_COMPUTE_PIPELINE, NO_SAMPLER, SamplerId,
} from "./handles";

struct ComputeProgram {
	source: (index: int32) => GPUShaderModuleDescriptor;
	index: int32;
	slots: uint32;
	views: uint32;
	samplers: uint32;
	uniforms: uint32;
	uniformBytes: int32[DOOR_UNIFORM_SLOTS];
	pipeline: GPUComputePipeline;
	uniformGroup: GPUBindGroup;
	groupRing: uint32;
}

let programs: Vec<ComputeProgram> = [];
let builtFor: int32 = 0;
let computePass: GPUComputePassEncoder = { id: 0 };
// The program whose pipeline this pass applied last, -1 for none, and whether its storage
// slots, if it has any, were bound since.
let applied: int32 = -1;
let bound = false;
let appliedBlocks: uint32 = 0;
let uniformOffsets: uint32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
let uniformRings: uint32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];

function bitOf(slot: int32): uint32 { return (1 as uint32) << (slot as uint32); }

function resourceSlot(program: int32, kind: string, group: int32, binding: int32): int32 {
	if (group != GPU_RESOURCE_GROUP || binding < 0 || binding >= DOOR_VIEW_SLOTS) {
		stop(`compute program ${program} binds a ${kind} at group ${group} binding ${binding}; ` +
			`the door takes group ${GPU_RESOURCE_GROUP}, slots 0..${DOOR_VIEW_SLOTS - 1}`);
	}
	return binding;
}

function uniformSlot(program: int32, group: int32, binding: int32): int32 {
	if (group != GPU_UNIFORM_GROUP || binding < 0 || binding >= DOOR_UNIFORM_SLOTS) {
		stop(`compute program ${program} reads a uniform block at group ${group} ` +
			`binding ${binding}; the door takes group ${GPU_UNIFORM_GROUP}, ` +
			`slots 0..${DOOR_UNIFORM_SLOTS - 1}`);
	}
	return binding;
}

function samplerSlot(program: int32, group: int32, binding: int32): int32 {
	const slot = binding - DOOR_SAMPLER_BINDING_BASE;
	if (group != GPU_RESOURCE_GROUP || slot < 0 || slot >= DOOR_SAMPLER_SLOTS) {
		stop(`compute program ${program} binds a sampler at group ${group} binding ` +
			`${binding}; the door takes group ${GPU_RESOURCE_GROUP}, bindings ` +
			`${DOOR_SAMPLER_BINDING_BASE}..${DOOR_SAMPLER_BINDING_BASE + DOOR_SAMPLER_SLOTS - 1}`);
	}
	return slot;
}

function takeBinding(this ref record: ComputeProgram, binding: GPUShaderBinding): void {
	const kind = binding.kind;
	if (kind == null) { return; }
	match (kind) {
		"uniform" => {
			const slot = uniformSlot(record.index, binding.group, binding.binding);
			record.uniforms |= bitOf(slot);
			record.uniformBytes[slot] = binding.size;
		},
		"storage-buffer" => {
			record.slots |=
				bitOf(resourceSlot(record.index, kind, binding.group, binding.binding));
		},
		"texture" | "storage-texture" => {
			record.views |=
				bitOf(resourceSlot(record.index, kind, binding.group, binding.binding));
		},
		"sampler" => {
			if (binding.binding != DUMMY_SAMPLER_BINDING) {
				record.samplers |=
					bitOf(samplerSlot(record.index, binding.group, binding.binding));
			}
		},
	}
}

// `source(i)` builds the module of program i for i in 0..count. A compute program binds as a
// render program does: uniform blocks in group 0, storage buffers, textures, storage textures
// and samplers in group 1; any other binding is refused here.
export function registerComputePrograms(
	source: (index: int32) => GPUShaderModuleDescriptor,
	count: int32,
): int32 {
	const base = programs.length as int32;
	for (let i = 0; i < count; i++) {
		const reflected = source(i);
		if (reflected.computeCode == "" && reflected.computeBytecode.length == 0) {
			stop(`compute program ${i} has no compute stage`);
		}
		let record: ComputeProgram = {
			source,
			index: i,
			pipeline: { id: 0 },
			uniformGroup: { id: 0 },
			groupRing: 0,
		};
		for (const binding of reflected.bindings) { record.takeBinding(binding); }
		programs.push(record);
	}
	return base;
}

function registered(program: int32): int32 {
	if (program < 0 || program >= (programs.length as int32)) {
		stop(`unregistered compute program id ${program}`);
	}
	return program;
}

// Bit n set when `program` binds a storage buffer at slot n.
export function computeSlotMask(program: int32): uint32 {
	return programs[registered(program)].slots;
}

export function computeViewMask(program: int32): uint32 {
	return programs[registered(program)].views;
}

export function computeSamplerMask(program: int32): uint32 {
	return programs[registered(program)].samplers;
}

export function computeUniformMask(program: int32): uint32 {
	return programs[registered(program)].uniforms;
}

// Pipelines belong to the device that made them; a new setup leaves the registrations and drops
// the handles, as pipeline.ms does for a render cache.
function adoptContext(): void {
	const generation = doorContextGeneration();
	if (builtFor == generation) { return; }
	for (let i = 0; i < programs.length; i++) {
		programs[i].pipeline = { id: 0 };
		programs[i].uniformGroup = { id: 0 };
	}
	computePass = { id: 0 };
	applied = -1;
	bound = false;
	appliedBlocks = 0;
	builtFor = generation;
}

export function computePipelineFor(program: int32): ComputePipelineId {
	adoptContext();
	const at = registered(program);
	if (programs[at].pipeline.id != 0) { return programs[at].pipeline.id as ComputePipelineId; }
	const device = doorDevice();
	const descriptor = programs[at].source(programs[at].index);
	const module = device.createShaderModule(descriptor);
	if (module.id == 0) { stop(`the device refused the compute shader of program ${program}`); }
	const pipeline = device.createComputePipeline({
		label: descriptor.label,
		compute: { module, entryPoint: descriptor.computeEntryPoint },
	});
	if (pipeline.id == 0) { stop(`the device refused the compute pipeline of program ${program}`); }
	programs[at].pipeline = pipeline;
	if (programs[at].uniforms != 0) {
		programs[at].uniformGroup = doorUniformGroup(
			pipeline.getBindGroupLayout(GPU_UNIFORM_GROUP),
			programs[at].uniforms,
			programs[at].uniformBytes,
		);
		programs[at].groupRing = doorUniformRingId();
	}
	return pipeline.id as ComputePipelineId;
}

export function makeStorageBuffer<T>(data: Readonly<Span<T>>): BufferId {
	return doorMakeBufferOf(DOOR_BUFFER_STORAGE, data);
}

export function beginComputePass(): void {
	requireFeature(Feature.Compute, "beginComputePass");
	adoptContext();
	doorOpenComputePass();
	computePass = doorTakeLingeringComputePass();
	if (computePass.id == 0) { computePass = frameEncoder().beginComputePass({ label: null }); }
	applied = -1;
	bound = false;
	appliedBlocks = 0;
}

function resourceMask(record: ComputeProgram): uint32 {
	return record.slots | record.views | record.samplers;
}

export function applyComputePipeline(pipeline: ComputePipelineId): void {
	doorRequireComputePass("applyComputePipeline");
	let found = -1;
	for (let i = 0; i < programs.length; i++) {
		if (programs[i].pipeline.id == pipeline) { found = i as int32; }
	}
	if (pipeline == NO_COMPUTE_PIPELINE || found < 0) {
		stop(`applyComputePipeline of pipeline ${pipeline}, which computePipelineFor did not make`);
	}
	computePass.setPipeline({ id: pipeline });
	applied = found;
	bound = resourceMask(programs[found]) == 0;
	appliedBlocks = 0;
	uniformOffsets = [0, 0, 0, 0, 0, 0, 0, 0];
	uniformRings = [0, 0, 0, 0, 0, 0, 0, 0];
}

// `buffers[slot]` is the storage buffer of each slot the applied program binds.
export function applyComputeBindings(buffers: Readonly<Span<uint32>>): void {
	applyComputeResources(buffers, [], [], []);
}

function bindResources(
	record: ComputeProgram,
	resources: Readonly<Span<uint32>>,
	offsets: Readonly<Span<int64>>,
	sizes: Readonly<Span<int64>>,
	samplers: Readonly<Span<SamplerId>>,
): void {
	for (let slot = 0; slot < DOOR_VIEW_SLOTS; slot++) {
		if (((record.slots | record.views) & bitOf(slot)) == 0) { continue; }
		if (slot >= (resources.length as int32) || resources[slot] == 0) {
			const what = (record.slots & bitOf(slot)) != 0 ? "buffer" : "view";
			stop(`applyComputeBindings holds no ${what} for the slot ${slot} the program binds`);
		}
	}
	for (let slot = 0; slot < DOOR_SAMPLER_SLOTS; slot++) {
		if ((record.samplers & bitOf(slot)) == 0) { continue; }
		if (slot >= (samplers.length as int32) || samplers[slot] == NO_SAMPLER) {
			stop(`applyComputeBindings holds no sampler for the sampler slot ${slot} ` +
				"the program binds");
		}
	}
	if (resourceMask(record) != 0) {
		computePass.setBindGroup(
			GPU_RESOURCE_GROUP,
			doorStorageGroup(
				record.pipeline, record.slots, record.views, record.samplers,
				resources, offsets, sizes, samplers,
			),
			[],
		);
	}
}

// `resources[slot]` is the storage buffer or texture view of each slot the applied program
// binds, a buffer bound from byte `offsets[slot]` over `sizes[slot]` bytes or, for 0, the rest.
export function applyComputeResources(
	resources: Readonly<Span<uint32>>,
	offsets: Readonly<Span<int64>>,
	sizes: Readonly<Span<int64>>,
	samplers: Readonly<Span<SamplerId>>,
): void {
	doorRequireComputePass("applyComputeBindings");
	if (applied < 0) { stop("applyComputeBindings before applyComputePipeline"); }
	bindResources(programs[applied], resources, offsets, sizes, samplers);
	bound = true;
}

export function applyComputeUniformsOf<T>(slot: int32, data: Readonly<Span<T>>): void {
	doorRequireComputePass("applyComputeUniforms");
	if (applied < 0) { stop("applyComputeUniforms before applyComputePipeline"); }
	const reads: uint32 = programs[applied].uniforms;
	if (slot < 0 || slot >= DOOR_UNIFORM_SLOTS || (reads & bitOf(slot)) == 0) {
		stop(`applyComputeUniforms to slot ${slot}, where the program reads no uniform block`);
	}
	uniformOffsets[slot] = doorStageUniformsOf(data);
	uniformRings[slot] = doorUniformRingId();
	appliedBlocks |= bitOf(slot);
	let offsets: uint32[DOOR_UNIFORM_SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0];
	let n = 0;
	for (let s = 0; s < DOOR_UNIFORM_SLOTS; s++) {
		if ((reads & bitOf(s)) == 0) { continue; }
		offsets[n] = uniformOffsets[s];
		n++;
	}
	computePass.setBindGroup(GPU_UNIFORM_GROUP, appliedUniformGroup(), offsets[0..n]);
}

function appliedUniformGroup(): GPUBindGroup {
	const mask = programs[applied].uniforms;
	const mixed = doorUniformRingsMixed(mask, uniformRings);
	if (!mixed && programs[applied].groupRing == doorUniformRingId()) {
		return programs[applied].uniformGroup;
	}
	const layout = programs[applied].pipeline.getBindGroupLayout(GPU_UNIFORM_GROUP);
	if (mixed) {
		return doorUniformGroupThisFrame(
			layout, mask, programs[applied].uniformBytes, uniformRings,
		);
	}
	doorRetireUniformGroup(programs[applied].uniformGroup);
	programs[applied].uniformGroup = doorUniformGroup(layout, mask, programs[applied].uniformBytes);
	programs[applied].groupRing = doorUniformRingId();
	return programs[applied].uniformGroup;
}

function requireReady(call: string): void {
	doorRequireComputePass(call);
	if (applied < 0) { stop(`${call} before applyComputePipeline`); }
	if (!bound) {
		stop(`${call} with a pipeline whose storage slots were not bound since it was applied`);
	}
	const missing = programs[applied].uniforms & ~appliedBlocks;
	for (let s = 0; s < DOOR_UNIFORM_SLOTS; s++) {
		if ((missing & bitOf(s)) != 0) {
			stop(`${call} with a pipeline that reads a uniform block at slot ${s} and none was ` +
				"applied since the pipeline was set");
		}
	}
}

export function computeDispatch(x: int32, y: int32, z: int32): void {
	requireReady("computeDispatch");
	computePass.dispatchWorkgroups(x, y, z);
}

export function computeDispatchIndirect(buffer: BufferId, offset: int64): void {
	requireReady("computeDispatchIndirect");
	computePass.dispatchWorkgroupsIndirect({ id: buffer }, offset);
}

export function endComputePass(): void {
	doorCloseComputePass();
	doorLingerComputePass(computePass);
	computePass = { id: 0 };
	applied = -1;
	bound = false;
	appliedBlocks = 0;
}
