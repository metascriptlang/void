import { dx12Release } from "../d3d12.h";
import { FrameRing, NativeError } from "../frame.ms";
import { SubresourceRange } from "../tracker.ms";
import { GPU_MAX_UNIFORM_BLOCKS } from "../../types.ms";
import { slotOf } from "../../pool.ms";
import {
	DescriptorHeap,
	DescriptorHeapType,
	FreeListHeap,
	NO_HEAP,
	ScratchHeap,
	allocateIn,
	closedFreeList,
	closedScratch,
	descriptorHeap,
	handleAt,
	openFreeList,
	openScratch,
} from "./heap.ms";
import {
	DescriptorStats,
	VISIBLE_SAMPLER_MAXIMUM,
	VISIBLE_SAMPLER_MINIMUM,
	VISIBLE_VIEW_MAXIMUM,
	VISIBLE_VIEW_MINIMUM,
	VisibleHeap,
	closedVisible,
	openVisible,
	reclaim,
	releaseVisible,
} from "./visibleHeap.ms";

const INITIAL_VIEW_COUNT: int32 = 1024;
const INITIAL_SAMPLER_COUNT: int32 = 1024;
const INITIAL_TARGET_COUNT: int32 = 1024;
const INITIAL_ATTACHMENT_COUNT: int32 = 64;
export const NO_DESCRIPTOR: int32 = -1;

struct RetiredDescriptor {
	serial: uint64;
	index: int32;
}

export struct SamplerKey {
	filter: int32;
	addressU: int32;
	addressV: int32;
	addressW: int32;
	maxAnisotropy: int32;
	compare: int32;
	minLod: float32;
	maxLod: float32;
}

export struct ViewNative {
	shaderResource: int32;
	unordered: int32;
	texture: uint32;
	range: SubresourceRange;
}

export struct GroupTable {
	descriptors: Vec<int32>;
	generation: uint64;
	gpu: uint64;
}

struct GroupUniform {
	buffer: uint32;
	address: uint64;
	dynamicIndex: int32;
}

export struct GroupUse {
	buffer: uint32;
	view: uint32;
	state: uint32;
}

export struct GroupNative {
	uniforms: Vec<GroupUniform>;
	tables: Vec<GroupTable>;
	owned: Vec<int32>;
	uses: Vec<GroupUse>;
}

struct Bound {
	groups: uint32[2];
	offsets: uint32[GPU_MAX_UNIFORM_BLOCKS];
	dirty: boolean[2];
	signature: uint64;
}

export struct Descriptors {
	device: uint64;
	views: FreeListHeap;
	retiredViews: Vec<RetiredDescriptor>;
	samplers: DescriptorHeap;
	samplerKeys: Vec<SamplerKey>;
	targets: ScratchHeap;
	depths: ScratchHeap;
	attachments: FreeListHeap;
	depthAttachments: FreeListHeap;
	visibleViews: VisibleHeap;
	visibleSamplers: VisibleHeap;
	heapsSet: boolean;
	viewNatives: Vec<ViewNative>;
	samplerNatives: Vec<int32>;
	groups: Vec<GroupNative>;
	bound: Bound;
	stats: DescriptorStats;
}

const NO_RANGE: SubresourceRange = { baseMip: 0, mips: 0, baseLayer: 0, layers: 0 };
const NO_VIEW: ViewNative = {
	shaderResource: NO_DESCRIPTOR,
	unordered: NO_DESCRIPTOR,
	texture: 0,
	range: NO_RANGE,
};
const NO_GROUP: GroupNative = { uniforms: [], tables: [], owned: [], uses: [] };

export function closedDescriptors(): Descriptors {
	return {
		device: 0,
		views: closedFreeList(),
		retiredViews: [],
		samplers: NO_HEAP,
		samplerKeys: [],
		targets: closedScratch(),
		depths: closedScratch(),
		attachments: closedFreeList(),
		depthAttachments: closedFreeList(),
		visibleViews: closedVisible(),
		visibleSamplers: closedVisible(),
		heapsSet: false,
		viewNatives: [NO_VIEW],
		samplerNatives: [NO_DESCRIPTOR],
		groups: [NO_GROUP],
		bound: { signature: 0 },
		stats: { heapSwitches: 0, visibleHeapsMade: 0, tableCopies: 0, descriptorCopies: 0 },
	};
}

export function openDescriptors(device: uint64): Result<Descriptors, NativeError> {
	let d = closedDescriptors();
	d.device = device;
	const made = makeHeaps(d);
	if (!made.ok) {
		closeDescriptors(d);
		return Result.err(made.error);
	}
	return Result.ok(d);
}

function makeHeaps(ref d: Descriptors): Result<void, NativeError> {
	d.views = try openFreeList(d.device, DescriptorHeapType.View, INITIAL_VIEW_COUNT);
	d.samplers = try descriptorHeap(
		d.device,
		DescriptorHeapType.Sampler,
		INITIAL_SAMPLER_COUNT,
		false,
	);
	d.targets = try openScratch(d.device, DescriptorHeapType.RenderTarget, INITIAL_TARGET_COUNT);
	d.depths = try openScratch(d.device, DescriptorHeapType.DepthStencil, INITIAL_TARGET_COUNT);
	d.attachments = try openFreeList(
		d.device,
		DescriptorHeapType.RenderTarget,
		INITIAL_ATTACHMENT_COUNT,
	);
	d.depthAttachments = try openFreeList(
		d.device,
		DescriptorHeapType.DepthStencil,
		INITIAL_ATTACHMENT_COUNT,
	);
	d.visibleViews = try openVisible(
		d.device,
		DescriptorHeapType.View,
		VISIBLE_VIEW_MINIMUM,
		VISIBLE_VIEW_MAXIMUM,
	);
	d.visibleSamplers = try openVisible(
		d.device,
		DescriptorHeapType.Sampler,
		VISIBLE_SAMPLER_MINIMUM,
		VISIBLE_SAMPLER_MAXIMUM,
	);
	return Result.ok(null);
}

export function closeDescriptors(ref d: Descriptors): void {
	dx12Release(d.views.heap.native);
	dx12Release(d.samplers.native);
	dx12Release(d.targets.heap.native);
	dx12Release(d.depths.heap.native);
	dx12Release(d.attachments.heap.native);
	dx12Release(d.depthAttachments.heap.native);
	releaseVisible(d.visibleViews);
	releaseVisible(d.visibleSamplers);
	d = closedDescriptors();
}

export function allocateView(ref d: Descriptors): Result<int32, NativeError> {
	return allocateIn(d.device, d.views);
}

export function retireView(ref d: Descriptors, ring: FrameRing, index: int32): void {
	if (index != NO_DESCRIPTOR) { d.retiredViews.push({ serial: ring.recording(), index: index }); }
}

export function beginFrame(ref d: Descriptors, ring: FrameRing): void {
	d.targets.cursor = 0;
	d.depths.cursor = 0;
	d.heapsSet = false;
	d.visibleViews.generation += 1;
	d.visibleSamplers.generation += 1;
	reclaim(d.visibleViews.ring, ring.completed);
	reclaim(d.visibleSamplers.ring, ring.completed);
	d.bound = { signature: 0 };
	let kept: Vec<RetiredDescriptor> = [];
	for (const retired of d.retiredViews) {
		if (retired.serial > ring.completed) {
			kept.push(retired);
		} else {
			d.views.free.push(retired.index);
		}
	}
	d.retiredViews = kept;
}

export function viewHandle(this d: Descriptors, id: uint32): uint64 {
	const index = d.viewNatives[slotOf(id)].shaderResource;
	return index == NO_DESCRIPTOR ? 0 : d.views.heap.handleAt(index);
}

export function samplerHandle(this d: Descriptors, id: uint32): uint64 {
	return d.samplers.handleAt(d.samplerNatives[slotOf(id)]);
}

export function attachmentHandle(this d: Descriptors, depth: boolean, index: int32): uint64 {
	return (depth ? d.depthAttachments.heap : d.attachments.heap).handleAt(index);
}

export function stats(this d: Descriptors): DescriptorStats { return d.stats; }
