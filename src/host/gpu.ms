// Void sokol GPU — native, per-OS backend. @platform blocks pick the native deps
// (Metal on macOS/iOS, GLES3+EGL on Android); the extern surface is backend-agnostic.

@include("bridge.h");
import "../gpu/doorGpu";
when (c) {
	import "../gpu/doorExports";
}

when (macos && !voidDummy && !voidCpu) {
	@passL("-framework Cocoa");
	@passL("-framework QuartzCore");
	@passL("-framework Metal");
	@passL("-framework MetalKit");
	@compile("../platform/macos/window.m", "-fobjc-arc");
	@compile("./bridgeEmbed.m");
	@compile("./drawableRequest.m", "-fobjc-arc");
	@compile("./metalSurface.m", "-fobjc-arc");
}

when (windows && voidVulkan && !voidDummy && !voidCpu) {
	@passC("-DVOID_VULKAN");
	@compile("./bridgeWin.c");
	@compile("./windowVulkan.c");
	import "../webgpu/vulkan/window";
} else when (windows && voidGlCore && !voidDummy && !voidCpu) {
	@passC("-DVOID_GLCORE");
	@compile("./bridgeWin.c");
} else when (windows && !voidDummy && !voidCpu) {
	@passC("-DVOID_D3D12");
	@compile("./bridgeWin.c");
	import "../webgpu/d3d12/window";
}

when (windows && !voidDummy && !voidCpu) {
	@compile("../platform/win32/window.c");
	@passL("-ldxgi");
	@passL("-ldxguid");
	@passL("-ldwmapi");
	@passL("-limm32");
	@passL("-lcomctl32");
	@passL("-luser32");
	@passL("-lgdi32");
	@passL("-lshell32");
}

when (windows && voidGlCore && !voidDummy && !voidCpu) {
	@compile("./windowGl.c");
	@passL("-lopengl32");
}

when (android && voidVulkan && !voidDummy && !voidCpu) {
	@compile("./bridgeAndroidVulkan.c");
	import "../webgpu/vulkan/window";
} else when (android && !voidGles3 && !voidDummy && !voidCpu) {
	@compile("./bridgeAndroidVulkan.c", "-DVOID_ANDROID_SIDE=voidAndroidVk");
	@compile("./bridgeAndroid.c", "-DVOID_ANDROID_SIDE=voidAndroidGles");
	import "./androidBackendChoice";
	import "../webgpu/vulkan/window";
	@passL("-lEGL");
	@passL("-lGLESv3");
} else when (android && !voidDummy && !voidCpu) {
	@compile("./bridgeAndroid.c");
	@passL("-lEGL");
	@passL("-lGLESv3");
}

when (android && !voidDummy && !voidCpu) {
	@compile("./bridgeAndroidApp.c");
	@passL("-landroid");
	@passL("-llog");
}

when (ios && !voidWatch && !voidDummy && !voidCpu) {
	@compile("./bridgeIos.m");
	@compile("./metalSurface.m", "-fobjc-arc");
	@compile("./presentGate.m", "-fobjc-arc");
	@compile("./bridgeIosApp.m", "-fobjc-arc");
	@passL("-framework Metal");
	@passL("-framework QuartzCore");
	@passL("-framework CoreGraphics");
	@passL("-framework UIKit");
	@passL("-framework Foundation");
}

when (linux && !voidDummy && !voidCpu) {
	@compile("../platform/linux/window.c");
	@compile("./bridgeLinux.c");
	@passL("-lX11");
	@passL("-ldl");
	@passL("-lm");
}

when (linux && voidGles3 && !voidDummy && !voidCpu) {
	@passC("-DVOID_GLES3");
	@passL("-lEGL");
	@passL("-lGLESv2");
} else when (linux && voidGlx && !voidDummy && !voidCpu) {
	@passC("-DVOID_GLCORE");
	@passL("-lGL");
} else when (linux && !voidDummy && !voidCpu) {
	@passC("-DVOID_GLCORE");
	@passC("-DVOID_FORCE_EGL");
	@passL("-lEGL");
	@passL("-lGL");
}

when ((macos || windows || linux || (ios && !voidWatch) || android) && !voidDummy && !voidCpu) {
	@compile("./appWindowPlatform.c");
	import "./appWindowExports";
	import "./viewsExports";
	@compile("./bridge.c");
}

when (voidCpu) {
	@passC("-DVOID_CPU");
}

// A CPU build opens the same windows; -d:voidHeadless draws into memory and ends, for goldens and tests.
when (voidCpu && !voidDummy && !voidWatch && !voidHeadless && (macos || windows || linux)) {
	@passC("-DVOID_CPU_WINDOW");
	import "../webgpu/cpu/screenExports";
	import "./appWindowExports";
	@compile("./appWindowPlatform.c");
	@compile("./bridge.c");
	when (macos) {
		@compile("../platform/macos/window.m", "-fobjc-arc");
		@compile("./bridgeMacCpu.m", "-fobjc-arc");
		@passL("-framework Cocoa");
		@passL("-framework QuartzCore");
		@passL("-framework IOSurface");
	} else when (windows) {
		@compile("../platform/win32/window.c");
		@compile("./bridgeWin.c");
		@compile("./windowCpu.c");
		@passL("-ldwmapi");
		@passL("-limm32");
		@passL("-lcomctl32");
		@passL("-luser32");
		@passL("-lgdi32");
		@passL("-lshell32");
	} else {
		@compile("../platform/linux/window.c");
		@compile("./bridgeLinux.c");
		@passL("-lX11");
		@passL("-lXext");
		@passL("-ldl");
		@passL("-lm");
	}
} else when (voidDummy || voidCpu || voidWatch) {
	when (voidWatch && !voidDummy && !voidCpu && !voidWatchMetal) {
		import { refuseWatchBuild } from "./refuseWatchBuild";
		refuseWatchBuild();
	} else when (voidWatch && !voidDummy && !voidCpu) {
		@compile("./bridgeDummy.c", "-DVOID_WATCH -DVOID_WATCH_METAL");
		@compile("../platform/watchos/metalScreen.m", "-fobjc-arc");
		@compile("./bridge.c", "-DVOID_DUMMY -DVOID_HOST_VIEWS");
		import "./viewsExports";
	} else when (voidWatch) {
		@compile("./bridgeDummy.c", "-DVOID_WATCH");
	} else {
		@compile("./bridgeDummy.c");
	}
	@compile("./appWindowPlatform.c", "-DVOID_DUMMY");
	import "./appWindowExports";
	when (!voidWatch || voidDummy || voidCpu) {
		@compile("./bridge.c", "-DVOID_DUMMY");
	}
}

when ((macos || (windows && !voidGlCore) || linux || (ios && (!voidWatch || voidWatchMetal)) || android) && !voidDummy && !voidCpu) {
	import {
		exportCurrentView,
		exportDeviceEnsure,
		exportRegister,
		exportSetSampleCount,
		exportSetScreenDepth,
		exportSkipFrame,
		exportViewCreate,
		exportViewDestroy,
		exportViewFrame,
		exportViewReady,
		exportViewResize,
		exportViewShows,
		exportViewSwapChain,
	} from "./viewsExports";

	export type ViewId = int32;
	export const ViewInvalid: ViewId = 0 as int32;

	export function embedRegister(init: () => void, frame: () => void): void {
		exportRegister(init, frame);
	}
	export function setViewSampleCount(count: int32): void { exportSetSampleCount(count); }
	export function setScreenDepth(asked: boolean): void { exportSetScreenDepth(asked); }
	export function viewsDeviceEnsure(): void { exportDeviceEnsure(); }
	export function viewCreate(native: int64, w: int32, h: int32, scale: float32): ViewId {
		return exportViewCreate(native, w, h, scale);
	}
	export function viewResize(view: ViewId, w: int32, h: int32, scale: float32): void {
		exportViewResize(view, w, h, scale);
	}
	export function viewReady(view: ViewId): boolean { return exportViewReady(view) !== 0; }
	export function viewFrame(view: ViewId): boolean { return exportViewFrame(view) !== 0; }
	// Whether the view has shown a frame that nothing held back (holdFirstFrame).
	export function viewShows(view: ViewId): boolean { return exportViewShows(view) !== 0; }
	export function viewDestroy(view: ViewId): void { exportViewDestroy(view); }
	export function viewSwapChain(view: ViewId): int64 { return exportViewSwapChain(view); }
	// In a view's frame closure, in place of drawing and commit(), when nothing changed: the screen keeps
	// the last picture. False means the frame has to draw: this surface shows nothing of ours yet, or the
	// platform cannot skip (only Android on GLES can).
	export function skipFrame(): boolean { return exportSkipFrame() !== 0; }
	export function currentView(): ViewId { return exportCurrentView(); }
}

export * from "./gpuCommon";
