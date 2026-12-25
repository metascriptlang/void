import {
	GPUBindGroup,
	GPUBuffer,
	GPUColor,
	GPUCommandEncoder,
	GPUExtent3D,
	GPUIndexFormat,
	GPURenderPassColorAttachment,
	GPURenderPassDepthStencilAttachment,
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
import { MTLIndexType, MTLLoadAction, MTLStoreAction } from "./constants";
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
	mtlTakeTurn,
} from "./metal.h";

let passShowsScreen = false;

export function beginRenderPass(
	passEncoder: GPUCommandEncoder,
	descriptor: GPURenderPassDescriptor,
	extent: GPUExtent3D,
): GPURenderPassEncoder {
	passShowsScreen = false;
	beginFrame();
	mtlPassReset();
	clearBinds();
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (descriptor.colorAttachments[i].view.id == 0) { continue; }
		attachColor(i, descriptor.colorAttachments[i]);
	}
	if (descriptor.depthStencilAttachment.view.id != 0) {
		attachDepth(descriptor.depthStencilAttachment);
	}
	attachQueries(descriptor);
	if (passShowsScreen) { mtlTakeTurn(commandBuffer); }
	openRenderEncoder(descriptor.label);
	mtlSetViewport(encoder, 0.0, 0.0, extent.width, extent.height, 0.0, 1.0);
	bound.appliedPipeline = 0;
	invalidateBindings();
	return { id: 1 };
}

function attachColor(index: int32, attachment: GPURenderPassColorAttachment): void {
	const v = viewRecords.slotIndex(attachment.view.id);
	const resolveId = attachment.resolveTarget.id;
	const resolve = resolveTexture(v, resolveId);
	const r = resolveId == 0 ? v : viewRecords.slotIndex(resolveId);
	if (viewRecords.slots[v].swapchain) { passShowsScreen = true; }
	const color = attachment.clearValue;
	mtlPassColor(
		index,
		attachmentNative(v),
		viewRecords.slots[v].baseMip,
		viewRecords.slots[v].baseLayer,
		attachment.depthSlice,
		resolve,
		viewRecords.slots[r].baseMip,
		viewRecords.slots[r].baseLayer,
		loadAction(attachment.loadOp, index, "loadOp") as int32,
		storeAction(attachment.storeOp, resolve != null, index, "storeOp") as int32,
		color.r,
		color.g,
		color.b,
		color.a,
	);
}

function attachDepth(attachment: GPURenderPassDepthStencilAttachment): void {
	const v = viewRecords.slotIndex(attachment.view.id);
	const texture = textureRecords.slotIndex(viewRecords.slots[v].texture);
	const stencil = formatInfo(textureRecords.slots[texture].format, "depth format").stencil;
	const depthLoad = loadAction(
		attachment.depthLoadOp,
		-1,
		"depthStencilAttachment.depthLoadOp",
	);
	const depthStore = storeAction(
		attachment.depthStoreOp,
		false,
		-1,
		"depthStencilAttachment.depthStoreOp",
	);
	let stencilLoad = MTLLoadAction.DontCare;
	let stencilStore = MTLStoreAction.DontCare;
	if (stencil) {
		stencilLoad = loadAction(
			attachment.stencilLoadOp,
			-1,
			"depthStencilAttachment.stencilLoadOp",
		);
		stencilStore = storeAction(
			attachment.stencilStoreOp,
			false,
			-1,
			"depthStencilAttachment.stencilStoreOp",
		);
	}
	mtlPassDepth(
		attachmentNative(v),
		viewRecords.slots[v].baseMip,
		viewRecords.slots[v].baseLayer,
		depthLoad as int32,
		depthStore as int32,
		attachment.depthClearValue,
		stencil ? 1 : 0,
		stencilLoad as int32,
		stencilStore as int32,
		attachment.stencilClearValue & 0xFF,
	);
}

function attachQueries(descriptor: GPURenderPassDescriptor): void {
	const writes = descriptor.timestampWrites;
	if (writes.querySet.id != 0) {
		mtlPassSamples(
			querySets[querySetRecords.slotIndex(writes.querySet.id)].samples,
			writes.beginningOfPassWriteIndex,
			writes.endOfPassWriteIndex,
		);
	}
	const occlusionId = descriptor.occlusionQuerySet.id;
	if (occlusionId != 0) {
		mtlPassVisibility(querySets[querySetRecords.slotIndex(occlusionId)].visibility);
	}
}

function resolveTexture(colorView: int32, resolveId: uint32): Ptr<MtlTextureImpl> {
	if (resolveId != 0) { return attachmentNative(viewRecords.slotIndex(resolveId)); }
	return viewRecords.slots[colorView].swapchain ? views[colorView].swapchainResolve : NO_TEXTURE;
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

export function setBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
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

export function setViewport(
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
	mtlSetViewport(encoder, x, y, width, height, minDepth, maxDepth);
}

export function setBlendConstant(color: GPUColor): void {
	mtlSetBlendColor(encoder, color.r, color.g, color.b, color.a);
}

export function setStencilReference(reference: uint32): void {
	mtlSetStencilReference(encoder, reference);
}
