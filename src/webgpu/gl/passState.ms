import { GPUExtent3D } from "../types.ms";

struct PassState {
	swapchain: boolean;
	offscreen: boolean;
	width: int32;
	height: int32;
	colorMask: int32;
	colorViews: uint32[4];
	resolveViews: uint32[4];
	colorSlices: int32[4];
	depthView: uint32;
	depthStencil: boolean;
	discardColors: int32;
	discardDepth: boolean;
	discardStencil: boolean;
}

export let pass: PassState = { width: 0 };

export function resetPass(): void { pass = { width: 0 }; }

export function openPass(extent: GPUExtent3D): void {
	pass = { width: extent.width, height: extent.height };
}
