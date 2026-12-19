// Void sokol GPU — native, per-OS backend. @platform blocks pick the native deps
// (Metal on macOS/iOS, GLES3+EGL on Android); the extern surface is backend-agnostic.

@include("bridge.h");
import "../gpu/doorGpu";
when (c) {
	import "../gpu/doorExports";
}

when (macos && !voidDummy) {
	@passL("-framework Cocoa");
	@passL("-framework QuartzCore");
	@passL("-framework Metal");
	@passL("-framework MetalKit");
	@compile("../platform/macos/window.m", "-fobjc-arc");
	@compile("./bridgeEmbed.m");
	@compile("./metalSurface.m", "-fobjc-arc");
	@compile("./appWindowPlatform.c");
	import "./appWindowExports";
	import "./viewsExports";
	@compile("./bridge.c");
}

when (windows && voidVulkan && !voidDummy) {
	@passC("-DVOID_VULKAN");
	@compile("./bridgeWin.c");
	@compile("./windowVulkan.c");
	import "../webgpu/vulkan/window";
} else when (windows && voidGlCore && !voidDummy) {
	@passC("-DVOID_GLCORE");
	@compile("./bridgeWin.c");
} else when (windows && !voidDummy) {
	@passC("-DVOID_D3D12");
	@compile("./bridgeWin.c");
	import "../webgpu/d3d12/window";
}

when (windows && !voidDummy) {
	@compile("../platform/win32/window.c");
	@compile("./appWindowPlatform.c");
	import "./appWindowExports";
	import "./viewsExports";
	@compile("./bridge.c");
	@passL("-ldxgi");
	@passL("-ldxguid");
	@passL("-ldwmapi");
	@passL("-limm32");
	@passL("-lcomctl32");
	@passL("-luser32");
	@passL("-lgdi32");
	@passL("-lshell32");
}

when (windows && voidGlCore && !voidDummy) {
	@compile("./windowGl.c");
	@passL("-lopengl32");
}

when (android && voidVulkan && !voidDummy) {
	@compile("./bridgeAndroidVulkan.c");
	import "../webgpu/vulkan/window";
	import "./screenTurn";
} else when (android && !voidGles3 && !voidDummy) {
	@compile("./bridgeAndroidVulkan.c", "-DVOID_ANDROID_SIDE=voidAndroidVk");
	@compile("./bridgeAndroid.c", "-DVOID_ANDROID_SIDE=voidAndroidGles");
	import "./androidBackendChoice";
	import "../webgpu/vulkan/window";
	import "./screenTurn";
	@passL("-lEGL");
	@passL("-lGLESv3");
} else when (android && !voidDummy) {
	@compile("./bridgeAndroid.c");
	@passL("-lEGL");
	@passL("-lGLESv3");
}

when (android && !voidDummy) {
	@compile("./bridgeAndroidApp.c");
	@compile("./appWindowPlatform.c");
	import "./appWindowExports";
	import "./viewsExports";
	@compile("./bridge.c");
	@passL("-landroid");
	@passL("-llog");
}

when (ios && !voidDummy) {
	@compile("./bridgeIos.m");
	@compile("./metalSurface.m", "-fobjc-arc");
	@compile("./presentGate.m", "-fobjc-arc");
	@compile("./bridgeIosApp.m", "-fobjc-arc");
	@compile("./appWindowPlatform.c");
	import "./appWindowExports";
	import "./viewsExports";
	@compile("./bridge.c");
	@passL("-framework Metal");
	@passL("-framework QuartzCore");
	@passL("-framework CoreGraphics");
	@passL("-framework UIKit");
	@passL("-framework Foundation");
}

when (linux && !voidDummy) {
	@compile("../platform/linux/window.c");
	@compile("./bridgeLinux.c");
	@compile("./appWindowPlatform.c");
	import "./appWindowExports";
	import "./viewsExports";
	@compile("./bridge.c");
	@passL("-lX11");
	@passL("-ldl");
	@passL("-lm");
}

when (linux && voidGles3 && !voidDummy) {
	@passC("-DVOID_GLES3");
	@passL("-lEGL");
	@passL("-lGLESv2");
} else when (linux && voidGlx && !voidDummy) {
	@passC("-DVOID_GLCORE");
	@passL("-lGL");
} else when (linux && !voidDummy) {
	@passC("-DVOID_GLCORE");
	@passC("-DVOID_FORCE_EGL");
	@passL("-lEGL");
	@passL("-lGL");
}

when (voidDummy) {
	@compile("./bridgeDummy.c");
	@compile("./appWindowPlatform.c", "-DVOID_DUMMY");
	import "./appWindowExports";
	@compile("./bridge.c", "-DVOID_DUMMY");
}

when ((macos || (windows && !voidGlCore) || linux || ios || android) && !voidDummy) {
	import {
		exportCurrentView,
		exportDeviceEnsure,
		exportRegister,
		exportSetSampleCount,
		exportSkipFrame,
		exportViewCreate,
		exportViewDestroy,
		exportViewFrame,
		exportViewReady,
		exportViewResize,
		exportViewSwapChain,
	} from "./viewsExports";

	export type ViewId = int32;
	export const ViewInvalid: ViewId = 0 as int32;

	export function embedRegister(init: () => void, frame: () => void): void {
		exportRegister(init, frame);
	}
	export function setViewSampleCount(count: int32): void { exportSetSampleCount(count); }
	export function viewsDeviceEnsure(): void { exportDeviceEnsure(); }
	export function viewCreate(native: int64, w: int32, h: int32, scale: float32): ViewId {
		return exportViewCreate(native, w, h, scale);
	}
	export function viewResize(view: ViewId, w: int32, h: int32, scale: float32): void {
		exportViewResize(view, w, h, scale);
	}
	export function viewReady(view: ViewId): boolean { return exportViewReady(view) !== 0; }
	export function viewFrame(view: ViewId): boolean { return exportViewFrame(view) !== 0; }
	export function viewDestroy(view: ViewId): void { exportViewDestroy(view); }
	export function viewSwapChain(view: ViewId): int64 { return exportViewSwapChain(view); }
	// In a view's frame closure, in place of drawing and commit(), when nothing changed: the screen keeps
	// the last picture. False means the frame has to draw: this surface shows nothing of ours yet, or the
	// platform cannot skip (only Android on GLES can).
	export function skipFrame(): boolean { return exportSkipFrame() !== 0; }
	export function currentView(): ViewId { return exportCurrentView(); }
}

export * from "./gpuCommon";
