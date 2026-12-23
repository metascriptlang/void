import { put, record, slotIndex, textureRecords, viewRecords } from "../pool.ms";
import { formatInfo } from "./conv";
import { stop } from "./stop";
import { NO_TEXTURE, textures, views } from "./texture";
import { mtlKeepUntilFrameDone, mtlTextureFrom } from "./metal.h";

export struct NativeSwapchain {
	width: int32;
	height: int32;
	sampleCount: int32;
	renderView: Ptr<void> | null;
	resolveView: Ptr<void> | null;
	depthStencilView: Ptr<void> | null;
}

let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;

export function adoptSwapchain(color: uint32, depth: uint32): void {
	swapchainColor = color;
	swapchainDepth = depth;
	adoptSwapchainTexture(color, "NativeEnvironment.colorFormat");
	if (depth != 0) { adoptSwapchainTexture(depth, "NativeEnvironment.depthFormat"); }
}

function adoptSwapchainTexture(id: uint32, member: string): void {
	formatInfo(textureRecords.record(id).format, member);
	put(textures, id, textures[0]);
	put(views, textureRecords.record(id).swapchainView, views[0]);
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (swapchain.renderView === null) { stop("the native swapchain has no render view"); }
	const v = viewRecords.slotIndex(textureRecords.slots[textureRecords.slotIndex(swapchainColor)].swapchainView);
	views[v].swapchainTexture = mtlTextureFrom(swapchain.renderView);
	views[v].swapchainResolve = swapchain.resolveView === null ? NO_TEXTURE : mtlTextureFrom(swapchain.resolveView);
	mtlKeepUntilFrameDone(views[v].swapchainTexture);
	mtlKeepUntilFrameDone(views[v].swapchainResolve);
	textures[textureRecords.slotIndex(swapchainColor)].native = swapchain.sampleCount > 1 ? views[v].swapchainResolve : views[v].swapchainTexture;
	if (swapchainDepth != 0) {
		if (swapchain.depthStencilView === null) { stop("the canvas has a depth format and the native swapchain no depth view"); }
		const d = viewRecords.slotIndex(textureRecords.slots[textureRecords.slotIndex(swapchainDepth)].swapchainView);
		views[d].swapchainTexture = mtlTextureFrom(swapchain.depthStencilView);
		mtlKeepUntilFrameDone(views[d].swapchainTexture);
	}
}
