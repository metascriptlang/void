import { dx12DepthStencilView, dx12RenderTargetView } from "../d3d12.h";
import { FormatInfo } from "../conv.ms";
import { FrameRing, NativeError, checked } from "../frame.ms";
import { allocateIn, handleAt, scratchHandle } from "./heap.ms";
import { Descriptors } from "./state.ms";
import { VIEW_2D } from "./view.ms";

// D3D12 reads a render target or depth stencil descriptor when `OMSetRenderTargets` and the clears
// are recorded, not when the GPU runs them, so a freed index is reused at once without waiting on a
// fence.
export function makeAttachment(
	ref d: Descriptors,
	resource: uint64,
	info: FormatInfo,
	multisampled: boolean,
): Result<int32, NativeError> {
	if (info.depth) {
		const index = try allocateIn(d.device, d.depthAttachments);
		try checked(dx12DepthStencilView(
			d.device,
			resource,
			info.depthStencil,
			VIEW_2D,
			multisampled ? 1 : 0,
			0,
			0,
			d.depthAttachments.heap.handleAt(index),
		));
		return Result.ok(index);
	}
	const index = try allocateIn(d.device, d.attachments);
	try checked(dx12RenderTargetView(
		d.device,
		resource,
		info.renderTarget,
		VIEW_2D,
		multisampled ? 1 : 0,
		0,
		0,
		d.attachments.heap.handleAt(index),
	));
	return Result.ok(index);
}

export function freeAttachment(ref d: Descriptors, depth: boolean, index: int32): void {
	if (depth) { d.depthAttachments.free.push(index); } else { d.attachments.free.push(index); }
}

export function renderTargetHandle(
	ref d: Descriptors,
	ref ring: FrameRing,
): Result<uint64, NativeError> {
	return scratchHandle(d.device, ring, d.targets);
}

export function depthStencilHandle(
	ref d: Descriptors,
	ref ring: FrameRing,
): Result<uint64, NativeError> {
	return scratchHandle(d.device, ring, d.depths);
}
