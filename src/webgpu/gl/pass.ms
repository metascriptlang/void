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
import { attachmentMember } from "../types/stop.ms";
import { pipelineRecords, slotIndex, textureRecords, viewRecords } from "../pool.ms";
import { bound } from "./bound";
import { cache, cacheUnmaskColors, cacheUnmaskDepth, cacheUnmaskStencil } from "./cache";
import {
	GL_COLOR_ATTACHMENT0,
	GL_DEPTH_ATTACHMENT,
	GL_DRAW_FRAMEBUFFER,
	GL_FRAMEBUFFER,
	GL_READ_FRAMEBUFFER,
	GL_STENCIL_ATTACHMENT,
	GL_UNSIGNED_INT,
	GL_UNSIGNED_SHORT,
} from "./constants";
import { bindOffscreenFramebuffer, framebuffer, resolveView } from "./framebuffer";
import { closeMarks, openMarks } from "./passMarks";
import { openPass, pass } from "./passState";
import { pipelines } from "./pipeline";
import { setFramebufferSrgb } from "./profile";
import { applyStencilFaces } from "./renderState";
import { stop, stopOnMember } from "./stop";
import { textures } from "./texture";
import { views } from "./view";
import {
	oglBindFramebuffer,
	oglBlendColor,
	oglBlitColor,
	oglClearColor,
	oglClearDepth,
	oglClearDepthStencil,
	oglClearScreenColor,
	oglClearStencil,
	oglDepthRange,
	oglInvalidateAttachment,
	oglReadBuffer,
	oglScissor,
	oglViewport,
} from "./glCalls";

export function beginRenderPass(
	encoder: GPUCommandEncoder,
	descriptor: GPURenderPassDescriptor,
	extent: GPUExtent3D,
): GPURenderPassEncoder {
	openPass(extent);
	openMarks(descriptor.label, descriptor.timestampWrites);
	attachColors(descriptor);
	attachDepthStencil(descriptor.depthStencilAttachment);
	if (pass.swapchain && pass.offscreen) {
		stop(
			"a render pass mixes the canvas with offscreen attachments; GL draws the canvas " +
				"through framebuffer 0",
		);
	}
	if (pass.swapchain) {
		setFramebufferSrgb(false);
		oglBindFramebuffer(GL_FRAMEBUFFER, 0);
	} else {
		bindOffscreenFramebuffer();
	}
	resetDrawState();
	clearAttachments(descriptor);
	bound.appliedPipeline = 0;
	bound.vertexDirty = true;
	bound.indexDirty = true;
	bound.resourcesDirty = true;
	bound.uniformsDirty = true;
	return { id: 1 };
}

function attachColors(descriptor: GPURenderPassDescriptor): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment: Borrow<GPURenderPassColorAttachment> = descriptor.colorAttachments[i];
		if (attachment.view.id == 0) { continue; }
		if (viewRecords.slots[viewRecords.slotIndex(attachment.view.id)].swapchain) {
			if (i != 0) {
				stop(`colorAttachments[${i}] is the canvas, which GL draws only as attachment 0`);
			}
			if (attachment.resolveTarget.id != 0) {
				stop(
					"colorAttachments[0] is the canvas, whose multisampled default framebuffer " +
						"resolves itself on GL",
				);
			}
			pass.swapchain = true;
		} else {
			pass.offscreen = true;
		}
		pass.colorMask |= 1 << i;
		pass.colorSlices[i] = attachment.depthSlice;
		pass.colorViews[i] = attachment.view.id;
		pass.resolveViews[i] = resolveView(i, attachment.resolveTarget.id);
		if (isDiscard(attachment.storeOp, i, "storeOp")) { pass.discardColors |= 1 << i; }
	}
}

function attachDepthStencil(attachment: GPURenderPassDepthStencilAttachment): void {
	if (attachment.view.id == 0) { return; }
	const v = viewRecords.slotIndex(attachment.view.id);
	if (viewRecords.slots[v].swapchain) { pass.swapchain = true; } else { pass.offscreen = true; }
	pass.depthView = attachment.view.id;
	const t = textureRecords.slotIndex(viewRecords.slots[v].texture);
	pass.depthStencil = textures[t].info.stencil;
	pass.discardDepth = isDiscard(attachment.depthStoreOp, -1, "depthStoreOp");
	if (pass.depthStencil) {
		pass.discardStencil = isDiscard(attachment.stencilStoreOp, -1, "stencilStoreOp");
	}
}

function resetDrawState(): void {
	oglViewport(0, 0, pass.width, pass.height);
	oglScissor(0, 0, pass.width, pass.height);
	if (cache.depthRangeSet) {
		cache.depthRangeSet = false;
		oglDepthRange(0, 1);
	}
	if (cache.blendConstantSet) {
		cache.blendConstantSet = false;
		oglBlendColor(0, 0, 0, 0);
	}
	bound.stencilReference = 0;
}

function clearAttachments(descriptor: GPURenderPassDescriptor): void {
	const attachment: Borrow<GPURenderPassDepthStencilAttachment> =
		descriptor.depthStencilAttachment;
	const clearColors = colorsToClear(descriptor);
	const clearDepth = pass.depthView != 0 && isClear(attachment.depthLoadOp, -1, "depthLoadOp");
	const clearStencil = pass.depthStencil &&
		isClear(attachment.stencilLoadOp, -1, "stencilLoadOp");
	if (clearColors != 0) { cacheUnmaskColors(); }
	if (clearDepth) { cacheUnmaskDepth(); }
	if (clearStencil) { cacheUnmaskStencil(); }
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if ((clearColors & (1 << i)) == 0) { continue; }
		const color: Borrow<GPUColor> = descriptor.colorAttachments[i].clearValue;
		if (pass.swapchain) {
			oglClearScreenColor(color.r, color.g, color.b, color.a);
		} else {
			oglClearColor(i, color.r, color.g, color.b, color.a);
		}
	}
	const depth = attachment.depthClearValue;
	const stencil = (attachment.stencilClearValue & 0xFF) as int32;
	if (clearDepth && clearStencil) {
		oglClearDepthStencil(depth, stencil);
	} else if (clearDepth) {
		oglClearDepth(depth);
	} else if (clearStencil) {
		oglClearStencil(stencil);
	}
}

function colorsToClear(descriptor: GPURenderPassDescriptor): int32 {
	let mask = 0;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (
			pass.colorViews[i] != 0 &&
			isClear(descriptor.colorAttachments[i].loadOp, i, "loadOp")
		) {
			mask |= 1 << i;
		}
	}
	return mask;
}

function isClear(loadOp: string | null, index: int32, field: string): boolean {
	const name = loadOp ?? "";
	return match (name) {
		"clear" => true,
		"load" => false,
		_ => stopOnMember(attachmentMember(index, field), name),
	};
}

function isDiscard(storeOp: string | null, index: int32, field: string): boolean {
	const name = storeOp ?? "";
	if (name != "store" && name != "discard") {
		stopOnMember(attachmentMember(index, field), name);
	}
	return name == "discard";
}

export function endPass(): void {
	const resolved = resolveColors();
	const discards = pass.discardColors != 0 || pass.discardDepth || pass.discardStencil;
	if (!pass.swapchain && discards) {
		if (resolved) { oglBindFramebuffer(GL_FRAMEBUFFER, framebuffer); }
		discardAttachments();
	}
	closeMarks();
}

function resolveColors(): boolean {
	let readBound = false;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (pass.resolveViews[i] == 0) { continue; }
		if (!readBound) {
			oglBindFramebuffer(GL_READ_FRAMEBUFFER, framebuffer);
			readBound = true;
		}
		const r = viewRecords.slotIndex(pass.resolveViews[i]);
		oglBindFramebuffer(GL_DRAW_FRAMEBUFFER, views[r].resolveFramebuffer);
		oglReadBuffer(GL_COLOR_ATTACHMENT0 + i);
		oglBlitColor(pass.width, pass.height);
	}
	return readBound;
}

function discardAttachments(): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if ((pass.discardColors & (1 << i)) != 0) {
			oglInvalidateAttachment(GL_COLOR_ATTACHMENT0 + i);
		}
	}
	if (pass.discardDepth) { oglInvalidateAttachment(GL_DEPTH_ATTACHMENT); }
	if (pass.discardStencil) { oglInvalidateAttachment(GL_STENCIL_ATTACHMENT); }
}

export function setPipeline(pipeline: GPURenderPipeline): void {}

export function setVertexBuffer(slot: int32, buffer: GPUBuffer, offset: int64): void {
	bound.vertexDirty = true;
}

export function setIndexBuffer(buffer: GPUBuffer, format: GPUIndexFormat, offset: int64): void {
	const value: string = format;
	bound.indexType = match (value) {
		"uint16" => GL_UNSIGNED_SHORT,
		"uint32" => GL_UNSIGNED_INT,
		_ => stopOnMember("setIndexBuffer indexFormat", value),
	};
	bound.indexSize = bound.indexType == GL_UNSIGNED_SHORT ? 2 : 4;
	bound.indexDirty = true;
}

export function setBindGroup(
	index: int32,
	bindGroup: GPUBindGroup,
	dynamicOffsets: Readonly<Span<uint32>>,
): void {
	if (bindGroup.id == 0) { return; }
	if (index == GPU_UNIFORM_GROUP) {
		bound.uniformsDirty = true;
	} else {
		bound.resourcesDirty = true;
	}
}

export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	oglScissor(x, pass.swapchain ? pass.height - (y + height) : y, width, height);
}

export function setViewport(
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
	const left = x as int32;
	const top = y as int32;
	const viewWidth = width as int32;
	const viewHeight = height as int32;
	if (
		(left as float32) != x ||
		(top as float32) != y ||
		(viewWidth as float32) != width ||
		(viewHeight as float32) != height
	) {
		stop(
			`setViewport ${x},${y} ${width}x${height} is fractional: glViewport takes whole pixels`,
		);
	}
	oglViewport(
		left,
		pass.swapchain ? pass.height - (top + viewHeight) : top,
		viewWidth,
		viewHeight,
	);
	oglDepthRange(minDepth, maxDepth);
	cache.depthRangeSet = true;
}

export function setBlendConstant(color: GPUColor): void {
	oglBlendColor(color.r, color.g, color.b, color.a);
	cache.blendConstantSet = true;
}

export function setStencilReference(reference: uint32): void {
	bound.stencilReference = reference as int32;
	if (bound.appliedPipeline == 0) { return; }
	const p = pipelineRecords.slotIndex(bound.appliedPipeline);
	if (pipelines[p].stencil) { applyStencilFaces(pipelines[p]); }
}
