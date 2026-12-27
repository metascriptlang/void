import {
	askRenderPipeline,
	createRenderPipeline,
	getBindGroupLayout,
	renderPipelineWaits,
	startAskedPipelines,
} from "../../webgpu/device.ms";
import { GPUBindGroup, GPU_UNIFORM_GROUP } from "../../webgpu/types.ms";
import { device } from "./device";
import { IndexType, PipelineDescriptor, pipelineDescriptorOf } from "./pipelineDescriptor";
import { keepPipeline } from "./pipelines";
import { programPlace, programs, shaderProgram } from "./programs";
import { doorUniformGroup, uniformRing } from "./uniforms";
import { NO_PIPELINE, PipelineId } from "../handles";

// device.askRenderPipeline's ticket for the pipeline doorMakePipeline(description) will make.
@noinline export function doorAskPipeline(description: PipelineDescriptor): int32 {
	return device.askRenderPipeline(pipelineDescriptorOf(description));
}

export function doorStartAskedPipelines(): void { device.startAskedPipelines(); }

export function doorPipelineWaits(ticket: int32): boolean {
	return device.renderPipelineWaits(ticket);
}

@noinline export function doorMakePipeline(description: PipelineDescriptor): PipelineId {
	const reflected = programs[programPlace(shaderProgram(description.shader))];
	const indexType = description.indexType;
	const pipeline = device.createRenderPipeline(pipelineDescriptorOf(description));
	if (pipeline.id == 0) { return NO_PIPELINE; }
	let uniformGroup: GPUBindGroup = { id: 0 };
	if (reflected.uniformMask != 0) {
		uniformGroup = doorUniformGroup(
			pipeline.getBindGroupLayout(GPU_UNIFORM_GROUP),
			reflected.uniformMask,
			reflected.uniformBytes,
		);
	}
	keepPipeline({
		uniformBytes: reflected.uniformBytes,
		groupRing: uniformRing.id,
		pipeline,
		indexFormat: indexType == IndexType.Uint32 ? "uint32" : "uint16",
		indexed: indexType != IndexType.None,
		uniformMask: reflected.uniformMask,
		textureMask: reflected.textureMask,
		samplerMask: reflected.samplerMask,
		storageMask: reflected.storageMask,
		uniformGroup,
		stenciled: description.state.stencil != null,
	});
	return pipeline.id as PipelineId;
}
