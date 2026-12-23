import { GPUBufferUsage, GPU_DRAW_INDEXED_INDIRECT_STRIDE } from "../types/constants.ms";
import { hasFlag } from "../types/flags.ms";
import { GPUIndexFormat } from "../types/names.ms";
import { labelOf, refuse } from "../types/stop.ms";
import { PipelineRecord, VertexBufferRecord } from "../pool/records.ms";

export function firstInstanceRefusal(call: string, pipeline: string, firstInstance: int32): string {
	return `${call} with firstInstance ${firstInstance} on pipeline ${pipeline}: firstInstance ` +
		"must be 0 because the vertex stage reads instance_index";
}

export function vertexOffsetRefusal(
	call: string,
	pipeline: string,
	member: string,
	offset: int32,
): string {
	return `${call} with ${member} ${offset} on pipeline ${pipeline}: ${member} must be 0 ` +
		"because the vertex stage reads vertex_index";
}

export function dispatchIndirectRefusal(
	id: uint32,
	usage: int32,
	bufferSize: int64,
	offset: int64,
): string {
	if (!hasFlag(usage, GPUBufferUsage.INDIRECT as int32)) {
		return `dispatchWorkgroupsIndirect: GPUBuffer ${id} was created without INDIRECT`;
	}
	if (offset < 0 || offset % 4 != 0 || offset + 12 > bufferSize) {
		return `dispatchWorkgroupsIndirect offset ${offset} is not a multiple of 4 with 12 ` +
			`bytes inside GPUBuffer ${id} of ${bufferSize}`;
	}
	return "";
}

@noinline export function checkedDispatchIndirect(
	id: uint32,
	usage: int32,
	bufferSize: int64,
	offset: int64,
): void {
	refuse(dispatchIndirectRefusal(id, usage, bufferSize, offset));
}

// WebGPU draw and drawIndexed: every vertex and index a draw fetches lies inside the range bound
// to its slot (Dawn CommandBufferStateTracker.cpp:405-510, RenderEncoderBase.cpp:136-190). An
// indexed draw checks only its instance-step slots, since its indices pick the vertices.
export function drawSignRefusal(
	call: string,
	indexed: boolean,
	count: int32,
	instanceCount: int32,
	first: int32,
	firstInstance: int32,
): string {
	if (count >= 0 && instanceCount >= 0 && first >= 0 && firstInstance >= 0) { return ""; }
	const unsigned = indexed
		? ["indexCount", "instanceCount", "firstIndex", "firstInstance"]
		: ["vertexCount", "instanceCount", "firstVertex", "firstInstance"];
	const values = [count, instanceCount, first, firstInstance];
	for (let i = 0; i < 4; i++) {
		if (values[i] < 0) {
			return `${call} with ${unsigned[i]} ${values[i]}: WebGPU takes it as unsigned`;
		}
	}
	return "";
}

export function vertexRangeRefusal(
	call: string,
	slot: int32,
	layout: VertexBufferRecord,
	boundSize: int64,
	first: int32,
	count: int32,
): string {
	const strideCount = (first as int64) + (count as int64);
	if (strideCount == 0) { return ""; }
	const required = layout.stride == 0
		? layout.lastStride as int64
		: (strideCount - 1) * (layout.stride as int64) + (layout.lastStride as int64);
	if (required <= boundSize) { return ""; }
	const step = layout.instance ? "instance" : "vertex";
	return `${call} ${step} range (first ${first}, count ${count}) needs ${required} bytes of ` +
		`the vertex buffer at slot ${slot}, which has ${boundSize} bound`;
}

export function indexRangeRefusal(
	call: string,
	format: GPUIndexFormat | null,
	boundSize: int64,
	firstIndex: int32,
	indexCount: int32,
): string {
	if (format == null) { return `${call} has no index buffer bound`; }
	const required = ((firstIndex as int64) + (indexCount as int64)) * (format == "uint32" ? 4 : 2);
	if (required <= boundSize) { return ""; }
	return `${call} index range (first ${firstIndex}, count ${indexCount}, ${format}) needs ` +
		`${required} bytes of the index buffer, which has ${boundSize} bound`;
}

export function drawIndirectRefusal(
	call: string,
	buffer: uint32,
	usage: int32,
	bufferSize: int64,
	offset: int64,
	drawCount: int32,
): string {
	if (!hasFlag(usage, GPUBufferUsage.INDIRECT as int32)) {
		return `${call}: GPUBuffer ${buffer} was created without INDIRECT`;
	}
	if (drawCount < 0) {
		return `${call} with maxDrawCount ${drawCount}: the count cannot be negative`;
	}
	if (
		offset < 0 ||
		offset % 4 != 0 ||
		offset + (drawCount as int64) * GPU_DRAW_INDEXED_INDIRECT_STRIDE > bufferSize
	) {
		return `${call} offset ${offset} is not a multiple of 4 with ${drawCount} records of ` +
			`${GPU_DRAW_INDEXED_INDIRECT_STRIDE} bytes inside GPUBuffer ${buffer} of ` +
			`${bufferSize}`;
	}
	return "";
}

export function indirectPipelineRefusal(pipeline: PipelineRecord, call: string): string {
	if (pipeline.readsInstanceIndex) {
		return `${call} on pipeline ${labelOf(pipeline.label)}: the vertex stage reads ` +
			"instance_index, which backends count from different bases, and an indirect record " +
			"sets its firstInstance on the GPU";
	}
	if (pipeline.readsVertexIndex) {
		return `${call} on pipeline ${labelOf(pipeline.label)}: the vertex stage reads ` +
			"vertex_index, which backends count from different bases, and an indirect record " +
			"sets its baseVertex on the GPU";
	}
	return "";
}

export function indirectFeatureRefusal(call: string, firstInstance: boolean): string {
	if (firstInstance) { return ""; }
	return `${call} on a device without 'indirect-first-instance': a record's firstInstance ` +
		"would be undefined there";
}

// `limit` is the backend's maxComputeWorkgroupsPerDimension.
export function dispatchRefusal(x: int32, y: int32, z: int32, limit: int32): string {
	if (x < 0 || y < 0 || z < 0 || x > limit || y > limit || z > limit) {
		return `dispatchWorkgroups ${x},${y},${z} is outside 0..${limit}`;
	}
	return "";
}
