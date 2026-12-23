import { GPU_MAX_DYNAMIC_OFFSETS, GPU_MAX_VERTEX_BUFFERS } from "../types.ms";
import { MTLIndexType } from "./constants";

struct BoundState {
	appliedPipeline: uint32;
	indexType: MTLIndexType;
	indexBytes: int64;
	vertexDirty: boolean;
	resourcesDirty: boolean;
	uniformsDirty: boolean;
	vertexIds: uint32[GPU_MAX_VERTEX_BUFFERS];
	vertexOffsets: int64[GPU_MAX_VERTEX_BUFFERS];
	groupIds: uint32[2];
	dynamicOffsets: uint32[GPU_MAX_DYNAMIC_OFFSETS];
}

export let bound: BoundState = { appliedPipeline: 0 };

export function resetBound(): void { bound = { appliedPipeline: 0 }; }

@inline export function invalidateBindings(): void {
	bound.vertexDirty = true;
	bound.resourcesDirty = true;
	bound.uniformsDirty = true;
}
