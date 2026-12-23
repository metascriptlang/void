import { vulkanComputePipelineCreate, vulkanRenderPipelineCreate } from "../vulkan.h";
import { RenderPassCache } from "../pass";
import {
	NO_ALLOCATION,
	ResourceError,
	RetiredKind,
	VulkanResources,
	checked,
	retire,
} from "../resources";
import { GPUComputePipelineDescriptor, GPURenderPipelineDescriptor } from "../../types.ms";
import { checkedComputeModule } from "../../validate.ms";
import { put, slotOf, vacate } from "../../pool.ms";
import { entryName } from "./shader";
import { VulkanPipelines } from "./state";
import { pipelineWords } from "./words";

@passC("-I../../../../deps/vulkan-headers/include");

export function createRenderPipeline(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	ref cache: RenderPassCache,
	id: uint32,
	descriptor: GPURenderPipelineDescriptor,
): Result<void, ResourceError> {
	const words = try pipelineWords(p, r, cache, descriptor);
	let native: uint64 = 0;
	try checked(vulkanRenderPipelineCreate(
		words.layout,
		words.renderPass,
		words.vertexModule,
		words.vertexEntry,
		words.fragmentModule,
		words.fragmentEntry,
		words.state[0],
		words.vertex[0],
		words.bufferCount,
		words.attributeCount,
		words.targets[0],
		words.targetCount,
		words.depthBiasSlope,
		words.depthBiasClamp,
		native,
	));
	put(p.pipelines, id, { native: native, layout: words.layout });
	return Result.ok(null);
}

export function createComputePipeline(
	ref p: VulkanPipelines,
	id: uint32,
	descriptor: GPUComputePipelineDescriptor,
): Result<void, ResourceError> {
	const shader = p.shaders[slotOf(descriptor.compute.module.id)];
	const entry = entryName(descriptor.compute.entryPoint);
	checkedComputeModule(shader.compute, entry, shader.computeEntry);
	let native: uint64 = 0;
	try checked(vulkanComputePipelineCreate(shader.layout, shader.vertexOrCompute, entry, native));
	put(p.pipelines, id, { native: native, layout: shader.layout });
	return Result.ok(null);
}

export function destroyPipeline(ref p: VulkanPipelines, ref r: VulkanResources, id: uint32): void {
	retire(r, RetiredKind.Pipeline, p.pipelines[slotOf(id)].native, NO_ALLOCATION);
	vacate(p.pipelines, id);
}
