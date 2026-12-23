import {
	applyComputePipeline, applyComputeResources, computePipelineFor,
} from "../gpu/doorCompute.ms";

// Makes `program` the kernel of the open compute pass, with the buffers of `storage` by slot.
export function bindKernel(program: int32, storage: Readonly<Span<uint32>>): void {
	applyComputePipeline(computePipelineFor(program) as uint32);
	applyComputeResources(storage, [], [], []);
}
