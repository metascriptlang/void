import { NO_SET, SetAllocation } from "../descriptor";
import {
	BindingKind,
	GPUTextureViewDimension,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_SHADER_BINDINGS,
	GPU_RESOURCE_GROUP,
	stop,
} from "../../types.ms";

// Parked at ~/metascript/.inbox/compiler/2026-10-26-struct-field-array-size-const-chain.md:
// GPU_RESOURCE_GROUP + 1.
export const GROUPS: int32 = 2;

export struct ShaderBinding {
	group: int32;
	binding: int32;
	kind: BindingKind;
	stages: uint32;
	writable: boolean;
	size: int32;
	viewDimension: GPUTextureViewDimension | null;
}

export struct ShaderNative {
	compute: boolean;
	vertexOrCompute: uint64;
	fragment: uint64;
	vertexEntry: string;
	fragmentEntry: string;
	computeEntry: string;
	bindings: ShaderBinding[GPU_MAX_SHADER_BINDINGS];
	bindingCount: int32;
	sets: int32[GROUPS];
	layout: uint64;
}

struct PipelineNative {
	native: uint64;
	layout: uint64;
}

export struct GroupAccess {
	kind: BindingKind;
	writable: boolean;
	stages: uint32;
	id: uint32;
	firstMip: int32;
	mipCount: int32;
}

export struct BindGroupNative {
	allocation: SetAllocation;
	accesses: GroupAccess[GPU_MAX_BIND_GROUP_ENTRIES];
	accessCount: int32;
	rotated: SetAllocation;
}

struct Bound {
	compute: boolean;
	drew: boolean;
	appliedLayout: uint64;
	dirty: boolean[GROUPS];
}

export struct VulkanPipelines {
	shaders: Vec<ShaderNative>;
	pipelines: Vec<PipelineNative>;
	bindGroups: Vec<BindGroupNative>;
	bound: Bound;
}

export function openPipelines(): VulkanPipelines {
	if (GROUPS != GPU_RESOURCE_GROUP + 1) {
		stop(`vulkan: GROUPS is ${GROUPS}, the bind groups are ${GPU_RESOURCE_GROUP + 1}`);
	}
	return {
		shaders: [{ compute: false }],
		pipelines: [{ native: 0, layout: 0 }],
		bindGroups: [{ allocation: NO_SET }],
		bound: { compute: false },
	};
}

export function closePipelines(ref p: VulkanPipelines): void {
	p.shaders = [{ compute: false }];
	p.pipelines = [{ native: 0, layout: 0 }];
	p.bindGroups = [{ allocation: NO_SET }];
}
