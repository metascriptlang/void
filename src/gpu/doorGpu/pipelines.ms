import { destroy } from "../../webgpu/device.ms";
import { slotOf } from "../../webgpu/pool.ms";
import { GPUBindGroup, GPUIndexFormat, GPURenderPipeline } from "../../webgpu/types.ms";
import { stop } from "../stop";
import { currentPipeline, forgetPipeline } from "./openPass";
import { DOOR_UNIFORM_SLOTS } from "./slots";
import { PipelineId } from "../handles";

export struct PipelineRecord {
	pipeline: GPURenderPipeline;
	indexFormat: GPUIndexFormat;
	indexed: boolean;
	uniformMask: uint32;
	textureMask: uint32;
	samplerMask: uint32;
	storageMask: uint32;
	uniformBytes: int32[DOOR_UNIFORM_SLOTS];
	uniformGroup: GPUBindGroup;
	groupRing: uint32;
	stenciled: boolean;
}

export let pipelines: Vec<PipelineRecord> = [];
// The index in `pipelines` plus one of each pipeline by its pool slot, 0 for none.
let pipelineSlots: Vec<int32> = [];

export function forgetPipelines(): void {
	pipelines.length = 0;
	pipelineSlots.length = 0;
}

export function keepPipeline(record: PipelineRecord): void {
	pipelines.push(record);
	setPipelineSlot(record.pipeline.id, (pipelines.length - 1) as int32);
}

function setPipelineSlot(pipeline: uint32, index: int32): void {
	const slot = slotOf(pipeline);
	while (pipelineSlots.length <= slot) { pipelineSlots.push(0); }
	pipelineSlots[slot] = index + 1;
}

export function pipelineIndex(pipeline: PipelineId): int32 {
	if (currentPipeline >= 0 && pipelines[currentPipeline].pipeline.id == pipeline) {
		return currentPipeline;
	}
	const slot = slotOf(pipeline);
	if (slot < pipelineSlots.length && pipelineSlots[slot] != 0) {
		const index = pipelineSlots[slot] - 1;
		if (pipelines[index].pipeline.id == pipeline) { return index; }
	}
	stop(`apply of pipeline ${pipeline}, which the door did not make`);
}

export function doorDestroyPipeline(pipeline: PipelineId): void {
	for (let i = 0; i < pipelines.length; i++) {
		if (pipelines[i].pipeline.id != pipeline) { continue; }
		if (pipelines[i].uniformGroup.id != 0) { pipelines[i].uniformGroup.destroy(); }
		pipelines[i].pipeline.destroy();
		pipelineSlots[slotOf(pipeline)] = 0;
		const last = (pipelines.length - 1) as int32;
		if (i != last) {
			pipelines[i] = pipelines[last];
			setPipelineSlot(pipelines[i].pipeline.id, i as int32);
		}
		pipelines.pop();
		forgetPipeline();
		return;
	}
}
