import * as pipelines from "../pipeline";
import { vulkanAdapterDriverVersion } from "../vulkan.h";
import {
	KeptPipelines,
	noKeptPipelines,
	openKeptPipelines,
	pipelineMade,
	quietEnough,
	takePipelines,
} from "../pipelineCache";
import {
	askPipeline,
	pipelineWaits,
	startAskedPipelines as startWarming,
} from "../warmPipelines";
import {
	GPUComputePipelineDescriptor,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
} from "../../types.ms";
import { writeKept, writeKeptOnPool } from "../../keptFile";
import { natives, programs, ran, renderPasses, stopOnResource } from "./device";

let kept: KeptPipelines = noKeptPipelines();

// Mali's driver keeps nothing between runs (34 pipelines: 2.0 s, 17 ms from the file); desktop
// drivers have a cache of their own. The app's working folder is its files folder
// (bridgeAndroidApp.c enterFilesDir).
function keptPipelinesPath(): string {
	when (android) {
		return "vulkanPipelines.cache";
	} else {
		return "";
	}
}

export function openPipelineCache(): void {
	const opened = openKeptPipelines(keptPipelinesPath());
	if (!opened.ok) { stopOnResource("the pipeline cache", opened.error); }
	kept = opened.value;
}

export function closePipelineCache(): void {
	if (kept.grew && kept.path != "") {
		writeKept(kept.path, takePipelines(kept), vulkanAdapterDriverVersion());
	}
	kept = noKeptPipelines();
}

// Once per frame the host offers, drawn or not, so a still screen counts as quiet too.
export function keepQuietPipelines(): void {
	if (quietEnough(kept)) {
		writeKeptOnPool(kept.path, takePipelines(kept), vulkanAdapterDriverVersion());
	}
}

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	ran("createShaderModule", pipelines.createShaderModule(programs, natives, id, descriptor));
}

export function destroyShaderModule(module: GPUShaderModule): void {
	pipelines.destroyShaderModule(programs, natives, module.id);
}

export function createRenderPipeline(id: uint32, descriptor: GPURenderPipelineDescriptor): void {
	ran(
		"createRenderPipeline",
		pipelines.createRenderPipeline(programs, natives, renderPasses, id, descriptor),
	);
	pipelineMade(kept);
}

export function askRenderPipeline(descriptor: GPURenderPipelineDescriptor): int32 {
	const words = pipelines.pipelineWords(programs, natives, renderPasses, descriptor);
	if (!words.ok) { stopOnResource("askRenderPipeline", words.error); }
	return askPipeline(words.value);
}

export function startAskedPipelines(): void { startWarming(); }

export function renderPipelineWaits(ticket: int32): boolean { return pipelineWaits(ticket); }

export function createComputePipeline(id: uint32, descriptor: GPUComputePipelineDescriptor): void {
	ran("createComputePipeline", pipelines.createComputePipeline(programs, id, descriptor));
	pipelineMade(kept);
}

export function destroyRenderPipeline(pipeline: GPURenderPipeline): void {
	pipelines.destroyPipeline(programs, natives, pipeline.id);
}
