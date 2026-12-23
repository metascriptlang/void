struct BoundState {
	appliedPipeline: uint32;
	instanced: boolean;
	indexType: int32;
	indexSize: int32;
	stencilReference: int32;
	baseVertex: int32;
	firstInstance: int32;
	vertexDirty: boolean;
	indexDirty: boolean;
	resourcesDirty: boolean;
	uniformsDirty: boolean;
}

export let bound: BoundState = { appliedPipeline: 0 };

export function resetBound(): void { bound = { appliedPipeline: 0 }; }

struct ComputeState {
	dirty: boolean;
	pendingBarrier: boolean;
}

export let computeBound: ComputeState = { dirty: false };

export function resetComputeBound(): void { computeBound = { dirty: false }; }
