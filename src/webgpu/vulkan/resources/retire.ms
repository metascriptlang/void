import {
	vulkanBufferDestroy,
	vulkanImageDestroy,
	vulkanPipelineDestroy,
	vulkanQueryPoolDestroy,
	vulkanSamplerDestroy,
	vulkanShaderModuleDestroy,
	vulkanViewDestroy,
} from "../vulkan.h";
import { finishDeallocations } from "../descriptor";
import { MemoryAllocation } from "../memory";
import { queueCompleted, recordingSerial } from "../queue";
import { ResourceError, checked } from "../status";
import { freeMemory } from "./placement";
import { Retired, RetiredKind, VulkanResources } from "./state";

export function retire(ref r: VulkanResources, kind: RetiredKind, native: uint64, memory: MemoryAllocation): void {
	r.retired.push({ serial: recordingSerial(r.commandQueue), kind: kind, native: native, memory: memory });
}

export function freeRetired(ref r: VulkanResources, retired: Retired): void {
	match (retired.kind) {
		RetiredKind.Buffer | RetiredKind.Page => vulkanBufferDestroy(retired.native),
		RetiredKind.Image => vulkanImageDestroy(retired.native),
		RetiredKind.View => vulkanViewDestroy(retired.native),
		RetiredKind.Sampler => vulkanSamplerDestroy(retired.native),
		RetiredKind.Shader => vulkanShaderModuleDestroy(retired.native),
		RetiredKind.Pipeline => vulkanPipelineDestroy(retired.native),
		RetiredKind.QueryPool => vulkanQueryPoolDestroy(retired.native),
	};
	if (retired.memory.memory != 0) { freeMemory(r, retired.memory); }
}

export function collect(ref r: VulkanResources): Result<uint64, ResourceError> {
	let completed: uint64 = 0;
	try checked(queueCompleted(r.commandQueue, completed));
	let kept: Vec<Retired> = [];
	for (const retired of r.retired) {
		if (retired.serial > completed) {
			kept.push(retired);
		} else if (retired.kind == RetiredKind.Page && r.freePages.length == 0) {
			r.freePages.push({ native: retired.native, memory: retired.memory, next: 0 });
		} else {
			freeRetired(r, retired);
		}
	}
	r.retired = kept;
	finishDeallocations(r.descriptors, completed);
	return Result.ok(completed);
}
