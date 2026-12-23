import { NativeSwapchain } from "../types/nativeHandles.ms";
import { put, record, textureRecords } from "../pool.ms";
import { formatInfo } from "./conv";
import { textures } from "./texture";
import { views } from "./view";

export function adoptSwapchain(color: uint32, depth: uint32): void {
	adoptSwapchainTexture(color, "NativeEnvironment.colorFormat");
	if (depth != 0) { adoptSwapchainTexture(depth, "NativeEnvironment.depthFormat"); }
}

function adoptSwapchainTexture(id: uint32, member: string): void {
	put(textures, id, { info: formatInfo(textureRecords.record(id).format, member) });
	put(views, textureRecords.record(id).swapchainView, views[0]);
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
}
