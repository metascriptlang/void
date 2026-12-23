import {
	GPUBindGroup,
	GPUBuffer,
	GPUColor,
	GPUCommandEncoder,
	GPUExtent3D,
	GPUIndexFormat,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPURenderPipeline,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_UNIFORM_GROUP,
} from "../types.ms";
import {
	bindGroupRecords,
	querySetRecords,
	slotIndex,
	slotOf,
	textureRecords,
	viewRecords,
} from "../pool.ms";
import { bound, invalidateBindings } from "./bound";
import { MTLIndexType } from "./constants";
import { formatInfo, indexType, loadAction, storeAction } from "./conv";
import { beginFrame, closeRenderEncoder, commandBuffer, encoder, openRenderEncoder } from "./frame";
import { querySets } from "./query";
import { clearBinds } from "./stageBinds";
import { NO_TEXTURE, attachmentNative, views } from "./texture";
import {
	MtlTextureImpl,
	mtlPassColor,
	mtlPassDepth,
	mtlPassReset,
	mtlPassSamples,
	mtlPassVisibility,
	mtlPresentDrawable,
	mtlSetBlendColor,
	mtlSetScissorRect,
	mtlSetStencilReference,
	mtlSetViewport,
} from "./metal.h";

let passShowsScreen = false;

export function beginRenderPass(passEncoder: GPUCommandEncoder, descriptor: GPURenderPassDescriptor, extent: GPUExtent3D): GPURenderPassEncoder {
	passShowsScreen = false;
	beginFrame();
	mtlPassReset();
	clearBinds();
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const viewId = descriptor.colorAttachments[i].view.id;
		if (viewId == 0) { continue; }
		const v = viewRecords.slotIndex(viewId);
		const slice = descriptor.colorAttachments[i].depthSlice;
		const resolveId = descriptor.colorAttachments[i].resolveTarget.id;
		const resolve = resolveTexture(v, resolveId);
		const r = resolveId == 0 ? v : viewRecords.slotIndex(resolveId);
		if (viewRecords.slots[v].swapchain) { passShowsScreen = true; }
		const color = descriptor.colorAttachments[i].clearValue;
		mtlPassColor(
			i,
			attachmentNative(v),
			viewRecords.slots[v].baseMip,
			viewRecords.slots[v].baseLayer,
			slice,
			resolve,
			viewRecords.slots[r].baseMip,
			viewRecords.slots[r].baseLayer,
			loadAction(descriptor.colorAttachments[i].loadOp, i, "loadOp") as int32,
			storeAction(descriptor.colorAttachments[i].storeOp, resolve != null, i, "storeOp") as int32,
			color.r,
			color.g,
			color.b,
			color.a,
		);
	}
	const depthView = descriptor.depthStencilAttachment.view.id;
	if (depthView != 0) {
		const v = viewRecords.slotIndex(depthView);
		const info = formatInfo(textureRecords.slots[textureRecords.slotIndex(viewRecords.slots[v].texture)].format, "depth format");
		const attachment = descriptor.depthStencilAttachment;
		mtlPassDepth(
			attachmentNative(v),
			viewRecords.slots[v].baseMip,
			viewRecords.slots[v].baseLayer,
			loadAction(attachment.depthLoadOp, -1, "depthStencilAttachment.depthLoadOp") as int32,
			storeAction(attachment.depthStoreOp, false, -1, "depthStencilAttachment.depthStoreOp") as int32,
			attachment.depthClearValue,
			info.stencil ? 1 : 0,
			info.stencil ? loadAction(attachment.stencilLoadOp, -1, "depthStencilAttachment.stencilLoadOp") as int32 : 0,
			info.stencil ? storeAction(attachment.stencilStoreOp, false, -1, "depthStencilAttachment.stencilStoreOp") as int32 : 0,
			attachment.stencilClearValue & 0xFF,
		);
	}
	if (descriptor.timestampWrites.querySet.id != 0) {
		const q = querySetRecords.slotIndex(descriptor.timestampWrites.querySet.id);
		mtlPassSamples(querySets[q].samples, descriptor.timestampWrites.beginningOfPassWriteIndex, descriptor.timestampWrites.endOfPassWriteIndex);
	}
	if (descriptor.occlusionQuerySet.id != 0) { mtlPassVisibility(querySets[querySetRecords.slotIndex(descriptor.occlusionQuerySet.id)].visibility); }
	openRenderEncoder(descriptor.label);
	mtlSetViewport(encoder, 0.0, 0.0, extent.width, extent.height, 0.0, 1.0);
	bound.appliedPipeline = 0;
	invalidateBindings();
	return { id: 1 };
}

function resolveTexture(colorView: int32, resolveId: uint32): Ptr<MtlTextureImpl> {
	if (viewRecords.slots[colorView].swapchain && resolveId == 0) { return views[colorView].swapchainResolve; }
	if (resolveId == 0) { return NO_TEXTURE; }
	return attachmentNative(viewRecords.slotIndex(resolveId));
}

export function endPass(): void {
	closeRenderEncoder();
	if (passShowsScreen) { mtlPresentDrawable(commandBuffer); }
}

export function setPipeline(pipeline: GPURenderPipeline): void {}

export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	if (bound.vertexIds[slot] == buffer.id && bound.vertexOffsets[slot] == offset) { return; }
	bound.vertexIds[slot] = buffer.id;
	bound.vertexOffsets[slot] = offset;
	bound.vertexDirty = true;
}

export function setIndexBuffer(buffer: GPUBuffer, format: GPUIndexFormat, offset: int64): void {
	bound.indexType = indexType(format);
	bound.indexBytes = bound.indexType == MTLIndexType.UInt16 ? 2 : 4;
}

export function setBindGroup(index: int32, bindGroup: GPUBindGroup, dynamicOffsets: Readonly<Span<uint32>>): void {
	if (bindGroup.id == 0) { return; }
	let changed = bound.groupIds[index] != bindGroup.id;
	bound.groupIds[index] = bindGroup.id;
	if (index == GPU_UNIFORM_GROUP) {
		const count = bindGroupRecords.slots[slotOf(bindGroup.id)].dynamicCount;
		for (let i = 0; i < count; i++) {
			if (bound.dynamicOffsets[i] != dynamicOffsets[i]) { changed = true; }
			bound.dynamicOffsets[i] = dynamicOffsets[i];
		}
		if (changed) { bound.uniformsDirty = true; }
	} else if (changed) {
		bound.resourcesDirty = true;
	}
}

// Metal refuses a scissor rect outside the attachment; sokol clips it the same way (_sg_clipi).
export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	mtlSetScissorRect(encoder, x, y, width, height);
}

export function setViewport(x: float32, y: float32, width: float32, height: float32, minDepth: float32, maxDepth: float32): void {
	mtlSetViewport(encoder, x, y, width, height, minDepth, maxDepth);
}

export function setBlendConstant(color: GPUColor): void {
	mtlSetBlendColor(encoder, color.r, color.g, color.b, color.a);
}

export function setStencilReference(reference: uint32): void {
	mtlSetStencilReference(encoder, reference);
}
