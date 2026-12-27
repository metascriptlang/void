import {
	draw,
	drawIndexed,
	drawIndexedCounted,
	multiDrawIndexedIndirect,
	setPipeline,
	setScissorRect,
	setStencilReference,
} from "../../webgpu/device.ms";
import { stop } from "../stop";
import {
	currentPipeline,
	forgetApplied,
	holdStencilReference,
	pass,
	passHeight,
	passWidth,
	screenDropped,
	stencilReference,
	stopInComputePass,
	usePipeline,
} from "./openPass";
import { pipelineIndex, pipelines } from "./pipelines";
import { DOOR_UNIFORM_SLOTS, readsSlot } from "./slots";
import {
	DOOR_STAT_DRAWS,
	DOOR_STAT_PIPELINES,
	DOOR_STAT_PIPELINE_CHANGES,
	countStat,
} from "./stats";
import { clearUniformSlots, uniformStamps } from "./uniforms";
import { BufferId, PipelineId } from "../handles";

export function doorApplyPipeline(pipeline: PipelineId): void {
	stopInComputePass("applyPipeline");
	if (screenDropped) { return; }
	countStat(DOOR_STAT_PIPELINES, 1);
	const index = pipelineIndex(pipeline);
	if (index != currentPipeline) {
		countStat(DOOR_STAT_PIPELINE_CHANGES, 1);
		usePipeline(index);
		forgetApplied();
		pass.setPipeline(pipelines[currentPipeline].pipeline);
		clearUniformSlots();
	}
}

// Sets the stencil reference of the draws that follow, which h3d's driver sets per draw when it
// changed (h3d/impl/DX12Driver.hx:2516): a call with the value the pass already has does nothing.
// The pipeline applied last must have a stencil.
export function doorApplyStencilReference(reference: uint8): void {
	stopInComputePass("applyStencilReference");
	if (screenDropped) { return; }
	if (currentPipeline < 0) { stop("applyStencilReference before applyPipeline"); }
	if (!pipelines[currentPipeline].stenciled) {
		stop(`applyStencilReference on pipeline ${pipelines[currentPipeline].pipeline.id}, ` +
			"which has no stencil");
	}
	if (reference == stencilReference) { return; }
	holdStencilReference(reference);
	pass.setStencilReference(reference as uint32);
}

// The stencil reference the open pass has: 0 from its start until doorApplyStencilReference sets
// it.
export function doorStencilReference(): uint8 { return stencilReference; }

function requireAppliedBlocks(): void {
	const mask = pipelines[currentPipeline].uniformMask;
	for (let s = 0; s < DOOR_UNIFORM_SLOTS; s++) {
		if (readsSlot(mask, s) && uniformStamps[s] == 0) {
			stop(`draw with a pipeline that declares a uniform block at slot ${s} ` +
				"and none was applied since the pipeline was set");
		}
	}
}

export function doorDraw(
	base: int32, count: int32, instances: int32, firstInstance: int32 = 0,
): void {
	stopInComputePass("draw");
	if (screenDropped) { return; }
	countStat(DOOR_STAT_DRAWS, 1);
	if (currentPipeline >= 0) { requireAppliedBlocks(); }
	if (currentPipeline >= 0 && pipelines[currentPipeline].indexed) {
		pass.drawIndexed(count, instances, base, 0, firstInstance);
	} else {
		pass.draw(count, instances, base, firstInstance);
	}
}

// Heaps' drawInstanced with a command buffer: `drawCount` records of five uint32 (index count,
// instance count, first index, base vertex, first instance) from byte `offset` of `buffer`.
export function doorDrawIndirect(buffer: BufferId, offset: int64, drawCount: int32): void {
	if (screenDropped) { return; }
	beforeIndirect("drawIndirect");
	pass.multiDrawIndexedIndirect({ id: buffer }, offset, drawCount);
}

// One record from byte `offset` of `buffer` whose last three words stay 0: a compute pass writes its
// two counts alone, and the vertex stage may read vertex_index and instance_index.
export function doorDrawCounted(buffer: BufferId, offset: int64 = 0): void {
	if (screenDropped) { return; }
	beforeIndirect("drawCounted");
	pass.drawIndexedCounted({ id: buffer }, offset);
}

function beforeIndirect(call: string): void {
	stopInComputePass(call);
	countStat(DOOR_STAT_DRAWS, 1);
	if (currentPipeline < 0 || !pipelines[currentPipeline].indexed) {
		stop(`${call} needs an applied pipeline with an index buffer`);
	}
	requireAppliedBlocks();
}

export function doorApplyScissor(x: int32, y: int32, width: int32, height: int32): void {
	stopInComputePass("applyScissor");
	if (screenDropped) { return; }
	const left = Math.min(Math.max(x, 0), passWidth);
	const top = Math.min(Math.max(y, 0), passHeight);
	const right = Math.max(Math.min(x + width, passWidth), left);
	const bottom = Math.max(Math.min(y + height, passHeight), top);
	pass.setScissorRect(left, top, right - left, bottom - top);
}
