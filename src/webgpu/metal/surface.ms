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

function swapchainViewIndex(texture: uint32): int32 {
	return viewRecords.slotIndex(textureRecords.record(texture).swapchainView);
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	if (swapchain.renderView === null) { stop("the native swapchain has no render view"); }
	const color = mtlTextureFrom(swapchain.renderView);
	const resolve = swapchain.resolveView === null
		? NO_TEXTURE
		: mtlTextureFrom(swapchain.resolveView);
	mtlKeepUntilFrameDone(color);
	mtlKeepUntilFrameDone(resolve);
	const v = swapchainViewIndex(swapchainColor);
	views[v].swapchainTexture = color;
	views[v].swapchainResolve = resolve;
	const shown = swapchain.sampleCount > 1 ? resolve : color;
	textures[textureRecords.slotIndex(swapchainColor)].native = shown;
	if (swapchainDepth == 0) { return; }
	if (swapchain.depthStencilView === null) {
		stop("the canvas has a depth format and the native swapchain no depth view");
	}
	const depth = mtlTextureFrom(swapchain.depthStencilView);
	views[swapchainViewIndex(swapchainDepth)].swapchainTexture = depth;
	mtlKeepUntilFrameDone(depth);
}
