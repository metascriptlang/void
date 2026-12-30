import { GPURenderPipeline, GPURenderPipelineDescriptor } from "../types.ms";
import { put, vacate } from "../pool.ms";
import {
	createRenderPipeline as checkRenderPipeline,
	destroyRenderPipeline as forgetRenderPipeline,
} from "../dummy/pipeline";

export let descriptors: Vec<GPURenderPipelineDescriptor> = [{}];

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	checkRenderPipeline(id, descriptor);
	put(descriptors, id, descriptor);
}

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	forgetRenderPipeline(pipeline);
	vacate(descriptors, pipeline.id);
}
