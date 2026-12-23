import * as pipelines from "../pipeline";
import { GPUBuffer } from "../../types.ms";
import { natives, programs } from "./device";

export function draw(
	vertexCount: int32,
	instanceCount: int32,
	firstVertex: int32,
	firstInstance: int32,
): void {
	pipelines.draw(programs, natives, vertexCount, instanceCount, firstVertex, firstInstance);
}

export function drawIndexed(
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	pipelines.drawIndexed(
		programs,
		natives,
		indexCount,
		instanceCount,
		firstIndex,
		baseVertex,
		firstInstance,
	);
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	pipelines.multiDrawIndexedIndirect(programs, natives, buffer, offset, drawCount);
}
