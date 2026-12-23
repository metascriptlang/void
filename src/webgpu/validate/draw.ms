import {
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../types/constants.ms";
import { has } from "../types/deviceInfo.ms";
import { labelOf, refuse, stop } from "../types/stop.ms";
import { bindGroupRecords, bufferRecords, pipelineRecords, shaderRecords } from "../pool.ms";
import { alive, slotIndex } from "../pool/handles.ms";
import { PipelineRecord, VertexBufferRecord } from "../pool/records.ms";
import { ASPECT_ALL, ASPECT_GROUPS, ASPECT_INDEX, ASPECT_VERTEX, boundFacts } from "./bound.ms";
import { cachedFeatures } from "./deviceFacts.ms";
import {
	dispatchRefusal,
	drawIndirectRefusal,
	drawSignRefusal,
	firstInstanceRefusal,
	indexRangeRefusal,
	indirectFeatureRefusal,
	indirectPipelineRefusal,
	vertexOffsetRefusal,
	vertexRangeRefusal,
} from "./drawRules.ms";
import { drawRefusal, encoder } from "./encoder.ms";
import { markBufferRead, markGroupsRead, markVertexRead } from "./frame.ms";

const UNBOUNDED_RANGE: int64 = 1 << 40;

// Dawn ValidateOperation (CommandBufferStateTracker.cpp:513-530) and its lazy aspects (:339,
// :791-854): each aspect a draw needs (bind groups, vertex buffers, index buffer) is judged once
// and stays out of `stale` until a set call touches that aspect; the shader module and the pipeline
// are live handles that can die between draws, so they are read on every draw.
export function checkedDrawState(call: string, indexed: boolean): void {
	const stale = boundFacts.stale & (indexed ? ASPECT_ALL : ASPECT_GROUPS | ASPECT_VERTEX);
	if (stale != 0) { refuse(encoder.drawRefusal(call, indexed)); }
	const p = pipelineRecords.slotIndex(boundFacts.pipeline);
	if (!shaderRecords.alive(pipelineRecords.slots[p].shader)) {
		stop(`the shader module of GPURenderPipeline ${boundFacts.pipeline} was destroyed`);
	}
	if (stale == 0) { return; }
	const groups = (stale & ASPECT_GROUPS) != 0 ? pipelineRecords.slots[p].groups : 0;
	refuse(
		boundRefusal(
			(stale & ASPECT_VERTEX) != 0 ? pipelineRecords.slots[p].vertexSlots : 0,
			groups,
			false,
		),
	);
	if (groups != 0) { checkGroupOwners(groups, false); markGroupsRead(groups); }
	if ((stale & ASPECT_VERTEX) != 0) { markVertexRead(pipelineRecords.slots[p].vertexSlots); }
	if ((stale & ASPECT_INDEX) != 0) { markBufferRead(boundFacts.indexBuffer); }
	if ((stale & ASPECT_INDEX) != 0) {
		refuse(
			stripDrawRefusal(
				pipelineRecords.slots[p].strip,
				pipelineRecords.slots[p].stripIndexFormat == boundFacts.indexFormat,
			),
		);
	}
	if ((stale & ASPECT_VERTEX) != 0) { limitVertexRanges(p); }
	if ((stale & ASPECT_INDEX) != 0) { limitIndexRange(); }
	boundFacts.stale &= ~stale;
}

function boundSize(buffer: uint32, offset: int64): int64 {
	return bufferRecords.slots[bufferRecords.slotIndex(buffer)].size - offset;
}

// The strides a bound range holds, judged when its aspect was (wgpu render.rs:583-590 update_limits
// and :507, :525 validate_*_limit; Dawn CommandBufferStateTracker.cpp:405-510): a draw then
// compares first + count with a limit. A destroyed buffer gets the limit that no non-empty draw
// passes, so the slow path below names it as it always did.
function strideLimit(layout: VertexBufferRecord, bound: int64): int64 {
	if (bound < (layout.lastStride as int64)) { return 0; }
	if (layout.stride == 0) { return UNBOUNDED_RANGE; }
	return (bound - (layout.lastStride as int64)) / (layout.stride as int64) + 1;
}

function limitVertexRanges(p: int32): void {
	let vertex = UNBOUNDED_RANGE;
	let instance = UNBOUNDED_RANGE;
	let instanceUsed = 0;
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if ((pipelineRecords.slots[p].vertexSlots & (1 << slot)) == 0) { continue; }
		const id = boundFacts.vertexBuffers[slot];
		const layout = pipelineRecords.slots[p].vertexBuffers[slot];
		const limit = bufferRecords.alive(id)
			? strideLimit(layout, boundSize(id, boundFacts.vertexOffsets[slot]))
			: 0;
		if (layout.instance) {
			instanceUsed |= 1 << slot;
			if (limit < instance) { instance = limit; }
		} else if (limit < vertex) {
			vertex = limit;
		}
	}
	boundFacts.vertexLimit = vertex;
	boundFacts.instanceLimit = instance;
	boundFacts.vertexUsed = pipelineRecords.slots[p].vertexSlots;
	boundFacts.instanceUsed = instanceUsed;
}

function limitIndexRange(): void {
	const id = boundFacts.indexBuffer;
	if (!bufferRecords.alive(id)) { boundFacts.indexLimit = -1; return; }
	boundFacts.indexLimit = boundSize(id, boundFacts.indexOffset) /
		(boundFacts.indexFormat == "uint32" ? 4 : 2);
}

function boundBuffersAlive(slots: int32): boolean {
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if ((slots & (1 << slot)) != 0 && !bufferRecords.alive(boundFacts.vertexBuffers[slot])) {
			return false;
		}
	}
	return true;
}

export function checkedDrawRange(
	call: string,
	indexed: boolean,
	count: int32,
	instanceCount: int32,
	first: int32,
	firstInstance: int32,
): void {
	const instances = (firstInstance as int64) + (instanceCount as int64);
	const fits = (first as int64) + (count as int64) <=
		(indexed ? boundFacts.indexLimit : boundFacts.vertexLimit);
	if (
		fits &&
		count >= 0 &&
		instanceCount >= 0 &&
		first >= 0 &&
		firstInstance >= 0 &&
		instances <= boundFacts.instanceLimit &&
		boundBuffersAlive(indexed ? boundFacts.instanceUsed : boundFacts.vertexUsed) &&
		(!indexed || bufferRecords.alive(boundFacts.indexBuffer))
	) {
		return;
	}
	refuse(drawSignRefusal(call, indexed, count, instanceCount, first, firstInstance));
	if (indexed) {
		refuse(
			indexRangeRefusal(
				call,
				boundFacts.indexFormat,
				boundSize(boundFacts.indexBuffer, boundFacts.indexOffset),
				first,
				count,
			),
		);
	}
	const p = pipelineRecords.slotIndex(boundFacts.pipeline);
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if ((pipelineRecords.slots[p].vertexSlots & (1 << slot)) == 0) { continue; }
		const instance = pipelineRecords.slots[p].vertexBuffers[slot].instance;
		if (indexed && !instance) { continue; }
		const size = boundSize(boundFacts.vertexBuffers[slot], boundFacts.vertexOffsets[slot]);
		refuse(vertexRangeRefusal(call, slot, pipelineRecords.slots[p].vertexBuffers[slot], size,
			instance ? firstInstance : first, instance ? instanceCount : count));
	}
}

export function checkedDispatchBound(): void {
	const groups = pipelineRecords.slots[pipelineRecords.slotIndex(boundFacts.pipeline)].groups;
	refuse(boundRefusal(0, groups, true));
	if ((boundFacts.stale & ASPECT_GROUPS) == 0) { return; }
	checkGroupOwners(groups, true);
	markGroupsRead(groups);
	boundFacts.stale &= ~ASPECT_GROUPS;
}

// WebGPU (Validate encoder bind groups): a bind group is group-equivalent with the pipeline's
// layout only when it was made from that pipeline's own getBindGroupLayout, since every layout here
// is a default layout with that pipeline as its [[exclusivePipeline]]. Checked when the pipeline or
// a group was set.
export function groupOwnerRefusal(
	bindGroup: uint32,
	index: int32,
	owner: uint32,
	bound: uint32,
	compute: boolean,
): string {
	if (owner == bound) { return ""; }
	return `bind group ${bindGroup} (group ${index}) was made for ` +
		`${compute ? "GPUComputePipeline" : "GPURenderPipeline"} ${owner}, not the bound ` +
		`pipeline ${bound}`;
}

function checkGroupOwners(groups: int32, compute: boolean): void {
	for (let index = 0; index <= GPU_RESOURCE_GROUP; index++) {
		if ((groups & (1 << index)) == 0) { continue; }
		const id = boundFacts.bindGroups[index];
		refuse(
			groupOwnerRefusal(
				id,
				index,
				bindGroupRecords.slots[bindGroupRecords.slotIndex(id)].pipeline,
				boundFacts.pipeline,
				compute,
			),
		);
	}
}

// A slot or group the pipeline reads and the pass never set, as sokol refuses it at apply_bindings
// (sokol_gfx.h:25153 VALIDATE_ABND_EXPECTED_VBUF, 25196 views and 25268 samplers).
export function boundRefusal(vertexSlots: int32, groups: int32, compute: boolean): string {
	const missingGroups = groups & ~boundFacts.groupSet;
	if (missingGroups != 0) {
		const group = (missingGroups & 1) != 0 ? GPU_UNIFORM_GROUP : GPU_RESOURCE_GROUP;
		return `the ${compute ? "compute pipeline" : "pipeline"} reads bind group ${group}, ` +
			"which is not set";
	}
	const missingSlots = vertexSlots & ~boundFacts.vertexSet;
	if (missingSlots != 0) {
		return `the pipeline reads vertex buffer ${(missingSlots & 1) != 0 ? 0 : 1}, which is ` +
			"not set";
	}
	return "";
}

export function drawOffsetRefusal(
	pipeline: PipelineRecord,
	call: string,
	vertexMember: string,
	vertexOffset: int32,
	firstInstance: int32,
): string {
	if (firstInstance != 0 && pipeline.readsInstanceIndex) {
		return firstInstanceRefusal(call, labelOf(pipeline.label), firstInstance);
	}
	if (vertexOffset != 0 && pipeline.readsVertexIndex) {
		return vertexOffsetRefusal(call, labelOf(pipeline.label), vertexMember, vertexOffset);
	}
	return "";
}

export function checkedDrawOffsets(
	call: string,
	vertexMember: string,
	vertexOffset: int32,
	firstInstance: int32,
): void {
	refuse(
		drawOffsetRefusal(
			pipelineRecords.slots[pipelineRecords.slotIndex(boundFacts.pipeline)],
			call,
			vertexMember,
			vertexOffset,
			firstInstance,
		),
	);
}

// The checks of a record that holds counts alone.
export function checkedDrawCounted(
	call: string,
	buffer: uint32,
	offset: int64,
	drawCount: int32,
): void {
	checkedDrawState(call, true);
	const b = bufferRecords.slotIndex(buffer);
	refuse(
		drawIndirectRefusal(
			call,
			buffer,
			bufferRecords.slots[b].usage,
			bufferRecords.slots[b].size,
			offset,
			drawCount,
		),
	);
}

export function checkedDrawIndirect(
	call: string,
	buffer: uint32,
	offset: int64,
	drawCount: int32,
): void {
	checkedDrawCounted(call, buffer, offset, drawCount);
	refuse(
		indirectPipelineRefusal(
			pipelineRecords.slots[pipelineRecords.slotIndex(boundFacts.pipeline)],
			call,
		),
	);
	refuse(indirectFeatureRefusal(call, cachedFeatures().has("indirect-first-instance")));
}

// `matches` is whether the pipeline's strip index format is the bound index format; none never
// matches.
export function stripDrawRefusal(strip: boolean, matches: boolean): string {
	if (strip && !matches) {
		return "an indexed strip draw needs primitive.stripIndexFormat equal to the " +
			"setIndexBuffer format";
	}
	return "";
}

export function checkedDispatch(x: int32, y: int32, z: int32, limit: int32): void {
	refuse(dispatchRefusal(x, y, z, limit));
}
