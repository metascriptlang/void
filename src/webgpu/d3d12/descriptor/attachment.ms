import { dx12DepthStencilView, dx12RenderTargetView } from "../d3d12.h";
import { FormatInfo } from "../conv.ms";
import { FrameRing, NativeError, checked, retire } from "../frame.ms";
import { allocateIn, descriptorHeap, handleAt } from "./heap.ms";
import { Descriptors } from "./state.ms";
import { VIEW_2D } from "./view.ms";

// D3D12 reads a render target or depth stencil descriptor when `OMSetRenderTargets` and the clears are recorded,
// not when the GPU runs them, so a freed index is reused at once without waiting on a fence.
export function makeAttachment(ref d: Descriptors, resource: uint64, info: FormatInfo, multisampled: boolean): Result<int32, NativeError> {
	if (info.depth) {
		const index = try allocateIn(d.device, d.depthAttachments, d.freeDepthAttachments);
		try checked(dx12DepthStencilView(d.device, resource, info.depthStencil, VIEW_2D, multisampled ? 1 : 0, 0, 0, handleAt(d.depthAttachments, index)));
		return Result.ok(index);
	}
	const index = try allocateIn(d.device, d.attachments, d.freeAttachments);
	try checked(dx12RenderTargetView(d.device, resource, info.renderTarget, VIEW_2D, multisampled ? 1 : 0, 0, 0, handleAt(d.attachments, index)));
	return Result.ok(index);
}

export function freeAttachment(ref d: Descriptors, depth: boolean, index: int32): void {
	if (depth) { d.freeDepthAttachments.push(index); } else { d.freeAttachments.push(index); }
}

function scratchTarget(ref d: Descriptors, ref ring: FrameRing, depth: boolean): Result<uint64, NativeError> {
	const heap = depth ? d.depths : d.targets;
	let cursor = depth ? d.depthCursor : d.targetCursor;
	let current = heap;
	if (cursor == heap.capacity) {
		retire(ring, heap.native);
		current = try descriptorHeap(d.device, heap.kind, (heap.capacity * 3) >> 1, false);
		cursor = 0;
	}
	if (depth) {
		d.depths = current;
		d.depthCursor = cursor + 1;
	} else {
		d.targets = current;
		d.targetCursor = cursor + 1;
	}
	return Result.ok(handleAt(current, cursor));
}

export function renderTargetHandle(ref d: Descriptors, ref ring: FrameRing): Result<uint64, NativeError> {
	return scratchTarget(d, ring, false);
}

export function depthStencilHandle(ref d: Descriptors, ref ring: FrameRing): Result<uint64, NativeError> {
	return scratchTarget(d, ring, true);
}
