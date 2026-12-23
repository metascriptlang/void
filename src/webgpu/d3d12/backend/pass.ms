import {
	dx12ClearDepthStencil,
	dx12ClearRenderTarget,
	dx12Event,
	dx12SetBlendFactor,
	dx12SetPipelineState,
	dx12SetRenderTargets,
	dx12SetScissorRect,
	dx12SetStencilReference,
	dx12SetViewport,
} from "../d3d12.h";
import { slotOf, textureRecords, viewRecords } from "../../pool.ms";
import {
	GPUBuffer,
	GPUColor,
	GPUCommandEncoder,
	GPUExtent3D,
	GPUIndexFormat,
	GPURenderPassDepthStencilAttachment,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPURenderPipeline,
	GPU_MAX_COLOR_ATTACHMENTS,
} from "../../types.ms";
import { flushTransitions } from "../tracker.ms";
import {
	attachedNative,
	attachmentTarget,
	checkStoreOp,
	isClear,
	resolveInto,
} from "./attachment.ms";
import { swapchainColor } from "./canvas.ms";
import { EVENT_BEGIN } from "./debugGroup.ms";
import { commanded, natives, ring } from "./device.ms";
import { closePass, invalidateBindings, openPass, pass } from "./passState.ms";
import { pipelines } from "./pipeline.ms";

const CLEAR_DEPTH: int32 = 1;
const CLEAR_STENCIL: int32 = 2;

export function beginRenderPass(
	encoder: GPUCommandEncoder,
	passDescriptor: GPURenderPassDescriptor,
	extent: GPUExtent3D,
): GPURenderPassEncoder {
	openPass(passDescriptor.label != null, passDescriptor.timestampWrites);
	let targets: uint64[GPU_MAX_COLOR_ATTACHMENTS] = [0];
	let targetCount: int32 = 0;
	for (let i: int32 = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = passDescriptor.colorAttachments[i];
		if (attachment.view.id == 0) { continue; }
		checkStoreOp(attachment.storeOp, i, "storeOp");
		targets[i] = attachmentTarget(attachment.view.id, attachment.depthSlice, false);
		targetCount = i + 1;
		pass.colorViews[i] = attachment.view.id;
		pass.resolveViews[i] = attachment.resolveTarget.id;
	}
	const depthAttachment = passDescriptor.depthStencilAttachment;
	let depth: uint64 = 0;
	let stencil = false;
	if (depthAttachment.view.id != 0) {
		const texture = viewRecords.record(depthAttachment.view.id).texture;
		stencil = natives.textures[textureRecords.slotIndex(texture)].info.stencil;
		checkStoreOp(depthAttachment.depthStoreOp, -1, "depthStoreOp");
		if (stencil) { checkStoreOp(depthAttachment.stencilStoreOp, -1, "stencilStoreOp"); }
		depth = attachmentTarget(depthAttachment.view.id, 0, true);
	}
	commanded(flushTransitions(natives.tracker, ring.list));
	commanded(dx12SetRenderTargets(ring.list, targets[0], targetCount as uint32, depth));
	for (let i: int32 = 0; i < targetCount; i++) {
		if (
			pass.colorViews[i] == 0 ||
			!isClear(passDescriptor.colorAttachments[i].loadOp, i, "loadOp")
		) {
			continue;
		}
		const color = passDescriptor.colorAttachments[i].clearValue;
		commanded(dx12ClearRenderTarget(ring.list, targets[i], color.r, color.g, color.b, color.a));
	}
	if (depth != 0) { clearDepthStencil(depth, stencil, depthAttachment); }
	resetDrawState(extent);
	invalidateBindings();
	const label = passDescriptor.label;
	if (label != null) { commanded(dx12Event(ring.list, EVENT_BEGIN, label)); }
	return { id: 1 };
}

function clearDepthStencil(
	target: uint64,
	stencil: boolean,
	attachment: GPURenderPassDepthStencilAttachment,
): void {
	const clearDepth = isClear(attachment.depthLoadOp, -1, "depthLoadOp");
	const clearStencil = stencil && isClear(attachment.stencilLoadOp, -1, "stencilLoadOp");
	const flags = (clearDepth ? CLEAR_DEPTH : 0) | (clearStencil ? CLEAR_STENCIL : 0);
	if (flags == 0) { return; }
	commanded(dx12ClearDepthStencil(
		ring.list,
		target,
		flags,
		attachment.depthClearValue as float64,
		attachment.stencilClearValue & 0xFF,
	));
}

function resetDrawState(extent: GPUExtent3D): void {
	commanded(dx12SetViewport(
		ring.list,
		0.0,
		0.0,
		extent.width as float64,
		extent.height as float64,
		0.0,
		1.0,
	));
	commanded(dx12SetScissorRect(ring.list, 0, 0, extent.width, extent.height));
	commanded(dx12SetBlendFactor(ring.list, 0.0, 0.0, 0.0, 0.0));
	commanded(dx12SetStencilReference(ring.list, 0));
}

export function endPass(): void {
	for (let i: int32 = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (pass.colorViews[i] == 0) { continue; }
		const sourceView = viewRecords.record(pass.colorViews[i]);
		const s = textureRecords.slotIndex(sourceView.texture);
		const source = attachedNative(sourceView.texture, s);
		if (sourceView.texture == swapchainColor && textureRecords.slots[s].sampleCount > 1) {
			resolveInto(
				source,
				sourceView,
				textureRecords.slots[s],
				natives.textures[s],
				sourceView,
				textureRecords.slots[s],
			);
		}
		if (pass.resolveViews[i] == 0) { continue; }
		const targetView = viewRecords.record(pass.resolveViews[i]);
		const t = textureRecords.slotIndex(targetView.texture);
		resolveInto(
			source,
			sourceView,
			textureRecords.slots[s],
			attachedNative(targetView.texture, t),
			targetView,
			textureRecords.slots[t],
		);
	}
	closePass();
}

export function setPipeline(bound: GPURenderPipeline): void {
	const native = pipelines[slotOf(bound.id)];
	commanded(dx12SetPipelineState(ring.list, native.state, native.topology));
	pass.vertexDirty = true;
}

export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	pass.vertexDirty = true;
}

export function setIndexBuffer(buffer: GPUBuffer, format: GPUIndexFormat, offset: int64): void {
	pass.indexDirty = true;
}

export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	commanded(dx12SetScissorRect(ring.list, x, y, x + width, y + height));
}

export function setViewport(
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
	commanded(dx12SetViewport(
		ring.list,
		x as float64,
		y as float64,
		width as float64,
		height as float64,
		minDepth as float64,
		maxDepth as float64,
	));
}

export function setBlendConstant(color: GPUColor): void {
	commanded(dx12SetBlendFactor(ring.list, color.r, color.g, color.b, color.a));
}

export function setStencilReference(reference: uint32): void {
	commanded(dx12SetStencilReference(ring.list, reference));
}
