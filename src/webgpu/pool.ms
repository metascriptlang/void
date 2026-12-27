import { Pool, newPool, reset } from "./pool/handles.ms";
import {
	BindGroupRecord,
	BufferRecord,
	LayoutRecord,
	PipelineRecord,
	QuerySetRecord,
	SamplerRecord,
	ShaderRecord,
	TextureRecord,
	ViewRecord,
} from "./pool/records.ms";

export {
	Pool,
	PoolCore,
	SLOT_MASK,
	SLOT_SHIFT,
	alive,
	allocate,
	free,
	live,
	liveIds,
	newPool,
	put,
	record,
	release,
	reset,
	slotIndex,
	slotOf,
	store,
	vacate,
} from "./pool/handles.ms";
export {
	BindGroupRecord,
	BufferRecord,
	IdRecord,
	LayoutRecord,
	PipelineRecord,
	QuerySetRecord,
	QueryState,
	SamplerRecord,
	ShaderBindingRecord,
	ShaderRecord,
	TextureRecord,
	VertexBufferRecord,
	ViewRecord,
} from "./pool/records.ms";

export let bufferRecords: Pool<BufferRecord> = newPool<BufferRecord>("", "GPUBuffer", "buffer", { id: 0 });
export let textureRecords: Pool<TextureRecord> = newPool<TextureRecord>("", "GPUTexture", "texture", { id: 0, format: "rgba8unorm" });
export let viewRecords: Pool<ViewRecord> = newPool<ViewRecord>("", "GPUTextureView", "view", { id: 0, dimension: "2d" });
export let samplerRecords: Pool<SamplerRecord> = newPool<SamplerRecord>("", "GPUSampler", "sampler", { id: 0 });
export let shaderRecords: Pool<ShaderRecord> = newPool<ShaderRecord>("", "GPUShaderModule", "shader module", { id: 0 });
export let pipelineRecords: Pool<PipelineRecord> = newPool<PipelineRecord>("", "GPURenderPipeline", "render or compute pipeline", { id: 0 });
export let layoutRecords: Pool<LayoutRecord> = newPool<LayoutRecord>("", "GPUBindGroupLayout", "bind group layout", { id: 0 });
export let bindGroupRecords: Pool<BindGroupRecord> = newPool<BindGroupRecord>("", "GPUBindGroup", "bind group", { id: 0 });
export let querySetRecords: Pool<QuerySetRecord> = newPool<QuerySetRecord>("", "GPUQuerySet", "query set", { id: 0 });

function resetFor<T>(ref pool: Pool<T>, backend: string): void {
	reset(pool);
	pool.core.backend = backend;
}

export function resetRecords(backend: string): void {
	resetFor(bufferRecords, backend);
	resetFor(textureRecords, backend);
	resetFor(viewRecords, backend);
	resetFor(samplerRecords, backend);
	resetFor(shaderRecords, backend);
	resetFor(pipelineRecords, backend);
	resetFor(layoutRecords, backend);
	resetFor(bindGroupRecords, backend);
	resetFor(querySetRecords, backend);
}
