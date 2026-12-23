import { dx12Release } from "../d3d12.h";
import { put, slotOf, vacate } from "../../pool.ms";
import {
	GPUComputePipelineDescriptor,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUShaderBinding,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
} from "../../types.ms";
import * as descriptor from "../descriptor.ms";
import { retire } from "../frame.ms";
import * as pipeline from "../pipeline.ms";
import { descriptors, device, opened, ran, ring, setLabel, stopOnFrame } from "./device.ms";

let shaders: Vec<pipeline.ShaderNative> = [pipeline.NO_SHADER];
export let pipelines: Vec<pipeline.PipelineNative> = [pipeline.NO_PIPELINE];
export let layouts: Vec<descriptor.PipelineLayout> = [descriptor.NO_LAYOUT];

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	pipeline.createShaderModule(shaders, id, descriptor);
}

export function destroyShaderModule(module: GPUShaderModule): void {
	pipeline.destroyShaderModule(shaders, module.id);
}

export function askRenderPipeline(descriptor: GPURenderPipelineDescriptor): int32 {
	opened("askRenderPipeline");
	const shader = shaders[slotOf(descriptor.vertex.module.id)];
	return pipeline.askPipeline({
		device: device,
		words: pipeline.renderWords(shader, descriptor),
		signature: layoutFor(shader.bindings, false).signature,
		vertex: [...shader.vertex],
		pixel: [...shader.pixel],
	});
}

export function startAskedPipelines(): void { pipeline.startAskedPipelines(); }

export function renderPipelineWaits(ticket: int32): boolean { return pipeline.pipelineWaits(ticket); }

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	opened("createRenderPipeline");
	const shader = shaders[slotOf(descriptor.vertex.module.id)];
	adoptPipelineLayout(id, shader.bindings, false);
	const kept: uint64 = pipeline.takePipeline(descriptor.asked);
	if (kept != 0) {
		pipeline.adoptRenderPipeline(pipelines, id, descriptor, kept);
		setLabel(kept, descriptor.label);
		return;
	}
	ran(
		"createRenderPipeline",
		pipeline.createRenderPipeline(
			pipelines,
			device,
			layouts[slotOf(id)].signature,
			shader,
			id,
			descriptor,
		),
	);
	setLabel(pipelines[slotOf(id)].state, descriptor.label);
}

export function destroyRenderPipeline(destroyed: GPURenderPipeline): void {
	retire(ring, pipelines[slotOf(destroyed.id)].state);
	vacate(pipelines, destroyed.id);
	releasePipelineLayout(destroyed.id);
}

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	opened("createComputePipeline");
	const shader = shaders[slotOf(descriptor.compute.module.id)];
	adoptPipelineLayout(id, shader.bindings, true);
	ran(
		"createComputePipeline",
		pipeline.createComputePipeline(
			pipelines,
			device,
			layouts[slotOf(id)].signature,
			shader,
			id,
			descriptor,
		),
	);
	setLabel(pipelines[slotOf(id)].state, descriptor.label);
}

export function adoptPipelineLayout(
	pipeline: uint32,
	bindings: Readonly<Span<GPUShaderBinding>>,
	compute: boolean,
): void {
	put(layouts, pipeline, layoutFor(bindings, compute));
}

function layoutFor(
	bindings: Readonly<Span<GPUShaderBinding>>,
	compute: boolean,
): descriptor.PipelineLayout {
	opened("createPipelineLayout");
	const layout = descriptor.createPipelineLayout(descriptors, bindings, compute);
	if (!layout.ok) { stopOnFrame("createPipelineLayout", layout.error); }
	return layout.value;
}

export function releasePipelineLayout(pipeline: uint32): void {
	retire(ring, layouts[slotOf(pipeline)].signature);
	vacate(layouts, pipeline);
}

export function dropPipelines(): void {
	pipeline.giveUpPipelines();
	for (const layout of layouts) { dx12Release(layout.signature); }
	layouts = [descriptor.NO_LAYOUT];
	for (const native of pipelines) { dx12Release(native.state); }
	pipelines = [pipeline.NO_PIPELINE];
	shaders = [pipeline.NO_SHADER];
}
