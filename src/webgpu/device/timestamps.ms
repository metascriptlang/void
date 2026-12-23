import * as backend from "./backend";
import {
	GPUBindGroupDescriptor,
	GPUBuffer,
	GPUBufferUsage,
	GPUCommandEncoder,
	GPUComputePipeline,
	GPUDevice,
	GPU_RESOURCE_GROUP,
	timestampScaleOf,
} from "../types.ms";
import { destroy, storedBindGroup } from "./bindGroup";
import { createBuffer } from "./buffer";
import {
	beginComputePass,
	dispatchWorkgroups,
	end,
	setBindGroup,
	setPipeline,
} from "./computePass";
import { createComputePipeline, getBindGroupLayout } from "./pipeline";
import { writeBuffer } from "./queue";
import { createShaderModule } from "./shader";

when (!voidDummy && !js && (voidVulkan || (android && !voidGles3) || (windows && !voidGlCore))) {
	import { timestampsToNanosecondsShaderModule } from "../timestampModules.ms";
}

let requested: GPUDevice = { id: 0, queue: { id: 0 } };
export let timestampPipeline: uint32 = 0;
let timestampScale: uint32 = 0;
let timestampModule: uint32 = 0;

export function forgetTimestampPipeline(): void {
	timestampPipeline = 0;
	timestampScale = 0;
	timestampModule = 0;
}

export function convertTimestampsOn(device: GPUDevice): void {
	requested = device;
	forgetTimestampPipeline();
}

// The resolved queries bind as storage on a QUERY_RESOLVE buffer, Dawn's kInternalStorageBuffer
// (Buffer.cpp @da6952f30), so this group skips createBindGroup's STORAGE check.
export function convertTimestamps(encoder: GPUCommandEncoder, queryCount: int32, destination: GPUBuffer, destinationOffset: int64): void {
	when (!voidDummy && !js && (voidVulkan || (android && !voidGles3) || (windows && !voidGlCore))) {
		if (timestampPipeline == 0) {
			const module = requested.createShaderModule(timestampsToNanosecondsShaderModule());
			timestampPipeline = requested.createComputePipeline({ label: "timestampsToNanoseconds", compute: { module } }).id;
			timestampModule = module.id;
			const scale = timestampScaleOf(backend.timestampPeriod());
			const values: Vec<uint32> = [scale.multiplier, scale.rightShift];
			timestampScale = requested.createBuffer({ label: "timestampScale", size: 8, usage: (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_DST as int32) }).id;
			requested.queue.writeBuffer({ id: timestampScale }, 0, values);
		}
		const pipeline: GPUComputePipeline = { id: timestampPipeline };
		let descriptor = { label: "timestampsToNanoseconds", layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP) } as GPUBindGroupDescriptor;
		descriptor.entries[0] = { binding: 0, buffer: destination, offset: destinationOffset, size: (queryCount as int64) * 8 };
		descriptor.entries[1] = { binding: 1, buffer: { id: timestampScale }, size: 8 };
		const group = storedBindGroup(descriptor);
		const pass = encoder.beginComputePass({});
		pass.setPipeline(pipeline);
		pass.setBindGroup(GPU_RESOURCE_GROUP, group, []);
		pass.dispatchWorkgroups((queryCount + 7) / 8, 1, 1);
		pass.end();
		group.destroy();
	}
}
