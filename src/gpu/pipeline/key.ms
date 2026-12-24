// What a pipeline is made from and found by, as one value (h3d.impl.PipelineCache's signature).

import { IndexType } from "../doorGpu/pipelineDescriptor";
import { RenderState } from "../state";
import { TargetLayout } from "../target";

export struct PipelineKey {
	program: int32;
	layout: int32;
	indexType: IndexType;
	state: uint32;
	targets: uint32;
	// RenderState.stencilOps / stencilMasks: both 0 without a stencil.
	stencilOps: uint32;
	stencilMasks: uint32;
	depthBias: int32;
	depthSlope: float32;
	depthClamp: boolean;
	wireframe: boolean;
}

export function targetLayout(this key: PipelineKey): TargetLayout {
	return TargetLayout.fromFormatBits(key.targets);
}

export function renderState(this key: PipelineKey): RenderState {
	return RenderState.fromBits(key.state)
		.withStencil(RenderState.fromStencilWords(key.stencilOps, key.stencilMasks))
		.withDepthBias(key.depthBias, key.depthSlope)
		.withDepthClamp(key.depthClamp)
		.withWireframe(key.wireframe);
}

// `program=<id> layout=<id> colors=… depth=… sampleCount=… culling=…`: which pipeline a cache
// entry is, for logs and for comparing two entries by eye.
export function toString(this key: PipelineKey): string {
	return `program=${key.program} layout=${key.layout} ` +
		`indexType=${key.indexType.toString()} ` +
		`${key.targetLayout().toString()} ${key.renderState().toString()}`;
}
