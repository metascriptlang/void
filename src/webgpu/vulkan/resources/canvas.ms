import { formatInfo, swapchainRest, textureRest } from "../conv";
import { ResourceError } from "../status";
import { acquireTexture } from "../tracker";
import { quarterTurn } from "../turn";
import { GPUTextureUsage } from "../../types.ms";
import { put, slotOf, textureRecords, viewRecords } from "../../pool.ms";
import { retire } from "./retire";
import { NO_ALLOCATION, NO_TEXTURE, NO_VIEW, RetiredKind, VulkanResources } from "./state";
import { createImage } from "./texture";
import { createNativeView } from "./view";

export function adoptSwapchain(ref r: VulkanResources, color: uint32, depth: uint32): void {
	r.swapchainColor = color;
	r.swapchainDepth = depth;
	r.swapchainDepthView = depth == 0 ? 0 : textureRecords.record(depth).swapchainView;
	const colorRecord = textureRecords.record(color);
	put(r.textures, color, {
		native: 0,
		info: formatInfo(colorRecord.format, r.depthStencil, "NativeEnvironment.colorFormat"),
		rest: swapchainRest(),
		memory: NO_ALLOCATION,
	});
	put(r.views, colorRecord.swapchainView, NO_VIEW);
	if (depth == 0) { return; }
	const depthRecord = textureRecords.record(depth);
	const info = formatInfo(depthRecord.format, r.depthStencil, "NativeEnvironment.depthFormat");
	put(r.textures, depth, {
		native: 0,
		info: info,
		rest: textureRest(depthRecord.usage, info.aspect),
		memory: NO_ALLOCATION,
	});
	put(r.views, depthRecord.swapchainView, NO_VIEW);
}

function retireDepth(ref r: VulkanResources): void {
	const t = slotOf(r.swapchainDepth);
	const v = slotOf(r.swapchainDepthView);
	if (r.views[v].native != 0) { retire(r, RetiredKind.View, r.views[v].native, NO_ALLOCATION); }
	if (r.textures[t].native != 0) {
		retire(r, RetiredKind.Image, r.textures[t].native, r.textures[t].memory);
	}
	r.views[v] = NO_VIEW;
	r.textures[t].native = 0;
	r.textures[t].memory = NO_ALLOCATION;
}

export function retireCanvas(ref r: VulkanResources): void {
	if (r.swapchainDepth != 0) { retireDepth(r); }
	if (r.canvasMsaa.native != 0) {
		retire(r, RetiredKind.View, r.canvasMsaaView, NO_ALLOCATION);
		retire(r, RetiredKind.Image, r.canvasMsaa.native, r.canvasMsaa.memory);
	}
	r.canvasMsaa = NO_TEXTURE;
	r.canvasMsaaView = 0;
	r.canvasExtent = { width: 0, height: 0 };
}

function sizeCanvas(
	ref r: VulkanResources,
	width: int32,
	height: int32,
): Result<void, ResourceError> {
	if (r.canvasExtent.width == width && r.canvasExtent.height == height) {
		return Result.ok(null);
	}
	retireCanvas(r);
	if (r.swapchainDepth != 0) {
		let depth = textureRecords.record(r.swapchainDepth);
		depth.usage |= GPUTextureUsage.TRANSIENT_ATTACHMENT as int32;
		depth.width = width;
		depth.height = height;
		const t = slotOf(r.swapchainDepth);
		r.textures[t] = try createImage(r, r.textures[t].info, depth);
		const view = viewRecords.record(r.swapchainDepthView);
		r.views[slotOf(view.id)] = try createNativeView(r.textures[t], view);
	}
	let color = textureRecords.record(r.swapchainColor);
	if (color.sampleCount > 1) {
		color.width = width;
		color.height = height;
		r.canvasMsaa = try createImage(r, r.textures[slotOf(color.id)].info, color);
		const view = viewRecords.record(color.swapchainView);
		r.canvasMsaaView = (try createNativeView(r.canvasMsaa, view)).native;
	}
	r.canvasExtent = { width: width, height: height };
	return Result.ok(null);
}

export function acquireSwapchain(
	ref r: VulkanResources,
	width: int32,
	height: int32,
	image: uint64,
	view: uint64,
): Result<void, ResourceError> {
	if (r.adopted == image) { return Result.ok(null); }
	const color = slotOf(r.swapchainColor);
	r.textures[color].native = image;
	r.views[slotOf(textureRecords.slots[color].swapchainView)] = { native: view, binding: view };
	r.acquired = image;
	r.adopted = image;
	return quarterTurn(r.canvasTurn) ? sizeCanvas(r, height, width) : sizeCanvas(r, width, height);
}

export function presentSwapchain(ref r: VulkanResources, image: uint64): void {
	if (r.adopted != image) { acquireTexture(r.tracker, image, swapchainRest()); }
	r.adopted = 0;
}
