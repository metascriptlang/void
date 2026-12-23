import {
	BindingKind,
	GPUBuffer,
	GPU_DRAW_INDEXED_INDIRECT_STRIDE,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../types.ms";
import {
	bindGroupRecords,
	bufferRecords,
	samplerRecords,
	shaderRecords,
	slotIndex,
	slotOf,
	viewRecords,
} from "../pool.ms";
import { boundFacts, entryBytes, entryOf } from "../validate.ms";
import { bindGroups } from "./bindGroup";
import { bound, invalidateBindings } from "./bound";
import { liveBuffer } from "./buffer";
import { encoder } from "./frame";
import { PipelineSlot, VERTEX_BUFFER_BASE, pipelines } from "./pipeline";
import { samplers } from "./sampler";
import { shaders } from "./shader";
import {
	Stage,
	bindBuffer,
	bindSampler,
	bindTexture,
	noteLength,
	pushLengths,
} from "./stageBinds";
import { viewNative } from "./texture";
import { mtlDraw, mtlDrawIndexed, mtlDrawIndexedIndirect, mtlSetPipeline } from "./metal.h";

export function draw(
	vertexCount: int32,
	instanceCount: int32,
	firstVertex: int32,
	firstInstance: int32,
): void {
	if (instanceCount == 0) { return; }
	flush();
	const primitive = pipelines[slotOf(boundFacts.pipeline)].primitive as int32;
	mtlDraw(encoder, primitive, vertexCount, instanceCount, firstVertex, firstInstance);
}

export function drawIndexed(
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	if (instanceCount == 0) { return; }
	flush();
	const primitive = pipelines[slotOf(boundFacts.pipeline)].primitive as int32;
	const b = bufferRecords.slotIndex(boundFacts.indexBuffer);
	mtlDrawIndexed(
		encoder,
		primitive,
		liveBuffer(b),
		bound.indexType as int32,
		boundFacts.indexOffset + (firstIndex as int64) * bound.indexBytes,
		indexCount,
		instanceCount,
		baseVertex,
		firstInstance,
	);
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	flush();
	const primitive = pipelines[slotOf(boundFacts.pipeline)].primitive as int32;
	const indices = liveBuffer(bufferRecords.slotIndex(boundFacts.indexBuffer));
	const records = liveBuffer(slotOf(buffer.id));
	for (let i = 0; i < drawCount; i++) {
		mtlDrawIndexedIndirect(
			encoder,
			primitive,
			indices,
			bound.indexType as int32,
			boundFacts.indexOffset,
			records,
			offset + (i as int64) * GPU_DRAW_INDEXED_INDIRECT_STRIDE,
		);
	}
}

function flush(): void {
	if (bound.appliedPipeline != boundFacts.pipeline) {
		applyPipeline(pipelines[slotOf(boundFacts.pipeline)]);
	}
	if (bound.vertexDirty) { applyVertexBuffers(); }
	if (bound.resourcesDirty) { applyResources(); }
	if (bound.uniformsDirty) { applyUniforms(); }
}

function applyPipeline(pipeline: PipelineSlot): void {
	mtlSetPipeline(
		encoder,
		pipeline.state,
		pipeline.depth,
		pipeline.cullMode as int32,
		pipeline.winding as int32,
		pipeline.depthBias,
		pipeline.depthBiasSlope,
		pipeline.depthBiasClamp,
		pipeline.depthClamp ? 1 : 0,
		pipeline.wireframe ? 1 : 0,
	);
	bound.appliedPipeline = boundFacts.pipeline;
	invalidateBindings();
}

function applyVertexBuffers(): void {
	const p = slotOf(boundFacts.pipeline);
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if (pipelines[p].strides[slot] == 0) { continue; }
		if (boundFacts.vertexBuffers[slot] == 0) { continue; }
		const native = liveBuffer(bufferRecords.slotIndex(boundFacts.vertexBuffers[slot]));
		const offset = boundFacts.vertexOffsets[slot];
		bindBuffer(Stage.Vertex, native, offset, VERTEX_BUFFER_BASE + slot);
	}
	bound.vertexDirty = false;
}

function applyResources(): void {
	const s = shaderRecords.slotIndex(pipelines[slotOf(boundFacts.pipeline)].shader);
	bound.resourcesDirty = false;
	if (shaders[s].resourceCount == 0) { return; }
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]);
	let vertexLengths = false;
	let fragmentLengths = false;
	for (let r = 0; r < bindGroups[g].resolvedCount; r++) {
		const binding = bindGroups[g].resolved[r];
		const e = binding.entry ?? entryOf(bindGroups[g], binding.binding);
		match (binding.kind) {
			BindingKind.Texture => {
				const texture = viewNative(viewRecords.slotIndex(binding.id));
				if (binding.vertexStage) { bindTexture(Stage.Vertex, texture, binding.nativeSlot); }
				if (binding.fragmentStage) {
					bindTexture(Stage.Fragment, texture, binding.nativeSlot);
				}
			},
			BindingKind.StorageBuffer => {
				const b = bufferRecords.slotIndex(binding.id);
				const native = liveBuffer(b);
				const bytes = entryBytes(bindGroups[g].entries[e], bufferRecords.slots[b].size);
				if (binding.vertexStage) {
					bindBuffer(Stage.Vertex, native, binding.offset, binding.nativeSlot);
					noteLength(Stage.Vertex, binding.nativeSlot, bytes);
					vertexLengths = true;
				}
				if (binding.fragmentStage) {
					bindBuffer(Stage.Fragment, native, binding.offset, binding.nativeSlot);
					noteLength(Stage.Fragment, binding.nativeSlot, bytes);
					fragmentLengths = true;
				}
			},
			BindingKind.Sampler => {
				const sampler = samplers[samplerRecords.slotIndex(binding.id)].native;
				if (binding.vertexStage) { bindSampler(Stage.Vertex, sampler, binding.nativeSlot); }
				if (binding.fragmentStage) {
					bindSampler(Stage.Fragment, sampler, binding.nativeSlot);
				}
			},
			BindingKind.Uniform | BindingKind.StorageTexture => { unreachable; },
		}
	}
	if (vertexLengths) { pushLengths(Stage.Vertex); }
	if (fragmentLengths) { pushLengths(Stage.Fragment); }
}

function applyUniforms(): void {
	const s = shaderRecords.slotIndex(pipelines[slotOf(boundFacts.pipeline)].shader);
	bound.uniformsDirty = false;
	if (shaders[s].uniformCount == 0) { return; }
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_UNIFORM_GROUP]);
	for (let u = 0; u < bindGroups[g].resolvedCount; u++) {
		const binding = bindGroups[g].resolved[u];
		if (binding.entry === null) { entryOf(bindGroups[g], binding.binding); }
		const offset = (boundFacts.dynamicOffsets[binding.dynamicIndex] as int64) + binding.offset;
		const native = liveBuffer(bufferRecords.slotIndex(binding.id));
		if (binding.vertexStage) { bindBuffer(Stage.Vertex, native, offset, binding.nativeSlot); }
		if (binding.fragmentStage) {
			bindBuffer(Stage.Fragment, native, offset, binding.nativeSlot);
		}
	}
}
