import {
	dx12Draw,
	dx12DrawIndexed,
	dx12ExecuteIndirect,
	dx12SetIndexBuffer,
	dx12SetVertexBuffer,
} from "../d3d12.h";
import { pipelineRecords, slotOf } from "../../pool.ms";
import { GPUBuffer, GPUIndexFormat, GPU_MAX_VERTEX_BUFFERS } from "../../types.ms";
import { boundFacts } from "../../validate.ms";
import { stop } from "../frame.ms";
import {
	STATE_INDEX_BUFFER,
	STATE_INDIRECT_ARGUMENT,
	STATE_VERTEX_AND_CONSTANT_BUFFER,
	flushTransitions,
} from "../tracker.ms";
import { applyBindings } from "./bindGroup.ms";
import { usedBuffer } from "./buffer.ms";
import { commanded, natives, ring } from "./device.ms";
import { drawIndexedSignature } from "./indirect.ms";
import { pass } from "./passState.ms";
import { pipelines } from "./pipeline.ms";

const DXGI_R16_UINT: int32 = 57;
const DXGI_R32_UINT: int32 = 42;

export function draw(
	vertexCount: int32,
	instanceCount: int32,
	firstVertex: int32,
	firstInstance: int32,
): void {
	if (instanceCount == 0) { return; }
	prepareDraw(false);
	commanded(dx12Draw(
		ring.list,
		vertexCount as uint32,
		instanceCount as uint32,
		firstVertex as uint32,
		firstInstance as uint32,
	));
}

export function drawIndexed(
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	if (instanceCount == 0) { return; }
	prepareDraw(true);
	commanded(dx12DrawIndexed(
		ring.list,
		indexCount as uint32,
		instanceCount as uint32,
		firstIndex as uint32,
		baseVertex,
		firstInstance as uint32,
	));
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	if (drawCount == 0) { return; }
	const used = usedBuffer(buffer.id, STATE_INDIRECT_ARGUMENT);
	prepareDraw(true);
	commanded(dx12ExecuteIndirect(
		ring.list,
		drawIndexedSignature,
		drawCount as uint32,
		used.native,
		used.base + (offset as uint64),
	));
}

function prepareDraw(indexed: boolean): void {
	if (pass.vertexDirty) { applyVertexBuffers(); }
	if (indexed && pass.indexDirty) { applyIndexBuffer(); }
	applyBindings(boundFacts.pipeline);
	commanded(flushTransitions(natives.tracker, ring.list));
}

function applyVertexBuffers(): void {
	const p = slotOf(boundFacts.pipeline);
	const slots = pipelineRecords.record(boundFacts.pipeline).vertexSlots;
	for (let slot: int32 = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if ((slots & (1 << slot)) == 0) { continue; }
		const used = usedBuffer(boundFacts.vertexBuffers[slot], STATE_VERTEX_AND_CONSTANT_BUFFER);
		const offset = boundFacts.vertexOffsets[slot];
		commanded(dx12SetVertexBuffer(
			ring.list,
			slot as uint32,
			used.address + (offset as uint64),
			(used.size - offset) as uint32,
			pipelines[p].strides[slot] as uint32,
		));
	}
	pass.vertexDirty = false;
}

function applyIndexBuffer(): void {
	const used = usedBuffer(boundFacts.indexBuffer, STATE_INDEX_BUFFER);
	const offset = boundFacts.indexOffset;
	commanded(dx12SetIndexBuffer(
		ring.list,
		used.address + (offset as uint64),
		(used.size - offset) as uint32,
		indexFormat(boundFacts.indexFormat!),
	));
	pass.indexDirty = false;
}

@noinline function stopOnIndexFormat(format: string): never {
	stop(`GPUIndexFormat '${format}' is not supported`);
}

function indexFormat(format: GPUIndexFormat): int32 {
	const value: string = format;
	return match (value) {
		"uint16" => DXGI_R16_UINT,
		"uint32" => DXGI_R32_UINT,
		_ => stopOnIndexFormat(value),
	};
}
