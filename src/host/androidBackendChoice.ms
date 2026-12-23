// Android with both backends: Vulkan unless a check of Flutter Impeller's selection says GLES,
// decided once per process before the first surface and never switched after it, and each
// voidPlatform* call handed to the side it chose. The checks are androidBackendChoice/deviceChecks.ms.

@include("viewsPlatform.h");
@include("../platform/swapchain.h");
@include("android/log.h");

import { chooseBackend } from "../webgpu/vulkanOrGl/backend.ms";
import {
	vulkanAdapterApiVersion,
	vulkanAdapterDeviceId,
	vulkanAdapterDriverVersion,
	vulkanAdapterName,
	vulkanAdapterVendorId,
} from "../webgpu/vulkan/vulkan.h";
import {
	apiMajor,
	apiMinor,
	apiPatch,
	badDriver,
	deqpLevel,
	platformRefusal,
	property,
} from "./androidBackendChoice/deviceChecks";

extern function androidLog(priority: int32, tag: cstring, text: cstring): int32 from "__android_log_write";
extern function voidFail(format: cstring, message: cstring): never;

extern function vulkanAndroidInstanceOpen(): cstring;
extern function vulkanAndroidSurfaceMake(native: Readonly<Ptr<void>> | null, ref surface: uint64): cstring;
extern function vulkanAndroidAdapterSelect(surface: uint64): cstring;
extern function vulkanAndroidDeviceMake(surface: uint64, ref doorFormat: int32): cstring;
extern function vulkanAndroidDoorSetup(doorFormat: int32): void;
extern function vulkanAndroidSurfaceAdopt(surface: uint64, w: int32, h: int32): Ptr<void> | null;
extern function vulkanAndroidClose(): void;

extern function voidAndroidGlesPlatformDeviceEnsure(): void;
extern function voidAndroidGlesPlatformSurfaceCreate(native: Readonly<Ptr<void>> | null, w: int32, h: int32): Ptr<void> | null;
extern function voidAndroidGlesPlatformSurfaceResize(surface: Ptr<void> | null, w: int32, h: int32): void;
extern function voidAndroidGlesPlatformSurfaceReady(surface: Ptr<void> | null): int32;
extern function voidAndroidGlesPlatformSurfaceAcquire(surface: Ptr<void> | null): int32;
extern function voidAndroidGlesPlatformSurfacePresent(surface: Ptr<void> | null): int32;
extern function voidAndroidGlesPlatformSurfaceDestroy(surface: Ptr<void> | null): void;
extern function voidAndroidGlesEmbedLoseContext(): void;
extern function voidAndroidGlesEmbedDetach(): void;
extern function voidAndroidGlesGfxSetup(): void;
extern function voidAndroidGlesSwapchainWidth(): int32;
extern function voidAndroidGlesSwapchainHeight(): int32;
extern function voidAndroidGlesSwapchainSampleCount(): int32;
extern function voidAndroidGlesSwapchainRenderView(): Ptr<void> | null;
extern function voidAndroidGlesSwapchainResolveView(): Ptr<void> | null;
extern function voidAndroidGlesSwapchainDepthStencilView(): Ptr<void> | null;
extern function voidAndroidGlesDriverPresent(): void;

extern function voidAndroidVkPlatformDeviceEnsure(): void;
extern function voidAndroidVkPlatformSurfaceCreate(native: Readonly<Ptr<void>> | null, w: int32, h: int32): Ptr<void> | null;
extern function voidAndroidVkPlatformSurfaceResize(surface: Ptr<void> | null, w: int32, h: int32): void;
extern function voidAndroidVkPlatformSurfaceReady(surface: Ptr<void> | null): int32;
extern function voidAndroidVkPlatformSurfaceAcquire(surface: Ptr<void> | null): int32;
extern function voidAndroidVkPlatformSurfacePresent(surface: Ptr<void> | null): int32;
extern function voidAndroidVkPlatformSurfaceDestroy(surface: Ptr<void> | null): void;
extern function voidAndroidVkEmbedLoseContext(): void;
extern function voidAndroidVkEmbedDetach(): void;
extern function voidAndroidVkGfxSetup(): void;
extern function voidAndroidVkSwapchainWidth(): int32;
extern function voidAndroidVkSwapchainHeight(): int32;
extern function voidAndroidVkSwapchainSampleCount(): int32;
extern function voidAndroidVkSwapchainRenderView(): Ptr<void> | null;
extern function voidAndroidVkSwapchainResolveView(): Ptr<void> | null;
extern function voidAndroidVkSwapchainDepthStencilView(): Ptr<void> | null;
extern function voidAndroidVkDriverPresent(): void;

enum Choice {
	Open,
	VulkanPending,
	Vulkan,
	Gles,
}

const ANDROID_LOG_INFO: int32 = 4;

let choice: Choice = Choice.Open;
let forcedVulkan: boolean = false;

function say(line: string): void {
	androidLog(ANDROID_LOG_INFO, "Void" as cstring, line as cstring);
}

@noinline function fail(message: string): never {
	voidFail("%s" as cstring, message as cstring);
}

function chooseGles(reason: string): void {
	choice = Choice.Gles;
	chooseBackend(0);
	say(`backend gles3: ${reason}`);
}

function fallBack(check: string, reason: string): void {
	vulkanAndroidClose();
	if (forcedVulkan) { fail(`debug.void.backend=vulkan, and ${reason}`); }
	chooseGles(`${check}: ${reason}; falling back to GLES in this process`);
	voidAndroidGlesPlatformDeviceEnsure();
}

function forcedBackend(): string {
	when (release || danger) {
		return "";
	} else {
		const value = property("debug.void.backend");
		if (value != "" && value != "vulkan" && value != "gles") {
			fail(`debug.void.backend is '${value}'; it takes vulkan or gles`);
		}
		return value;
	}
}

@exportName("voidPlatformDeviceEnsure")
export function platformDeviceEnsure(): void {
	if (choice == Choice.Vulkan) {
		voidAndroidVkPlatformDeviceEnsure();
		return;
	}
	if (choice == Choice.Gles) {
		voidAndroidGlesPlatformDeviceEnsure();
		return;
	}
	if (choice == Choice.VulkanPending) { return; }
	const forced = forcedBackend();
	if (forced == "gles") {
		chooseGles("forced by debug.void.backend=gles");
		voidAndroidGlesPlatformDeviceEnsure();
		return;
	}
	forcedVulkan = forced == "vulkan";
	const refusal = forcedVulkan ? "" : platformRefusal();
	if (refusal != "") {
		chooseGles(refusal);
		voidAndroidGlesPlatformDeviceEnsure();
		return;
	}
	choice = Choice.VulkanPending;
	const failure = vulkanAndroidInstanceOpen() as string;
	if (failure != "") { fallBack("check 3", failure); }
}

// The first surface makes the Vulkan device; until it does, a failed step or a bad driver falls back.
function firstVulkanSurface(native: Readonly<Ptr<void>> | null, w: int32, h: int32): Ptr<void> | null {
	if (native == null) {
		fallBack("check 5", "the first view has no ANativeWindow (an EGL pbuffer view)");
		return voidAndroidGlesPlatformSurfaceCreate(native, w, h);
	}
	let surface: uint64 = 0;
	let format: int32 = 0;
	let failure = vulkanAndroidSurfaceMake(native, surface) as string;
	if (failure == "") { failure = vulkanAndroidAdapterSelect(surface) as string; }
	if (failure != "") {
		fallBack("check 3", failure);
		return voidAndroidGlesPlatformSurfaceCreate(native, w, h);
	}
	const bad = forcedVulkan ? "" : badDriver();
	if (bad != "") {
		vulkanAndroidClose();
		chooseGles(bad);
		voidAndroidGlesPlatformDeviceEnsure();
		return voidAndroidGlesPlatformSurfaceCreate(native, w, h);
	}
	failure = vulkanAndroidDeviceMake(surface, format) as string;
	if (failure != "") {
		fallBack("check 5", failure);
		return voidAndroidGlesPlatformSurfaceCreate(native, w, h);
	}
	const api: uint32 = vulkanAdapterApiVersion();
	choice = Choice.Vulkan;
	chooseBackend(1);
	say(`backend vulkan: ${forcedVulkan ? "forced by debug.void.backend=vulkan" : "checks 1-4 passed"}; ` +
		`${vulkanAdapterName() as string}, Vulkan ${apiMajor(api)}.${apiMinor(api)}.${apiPatch(api)}, ` +
		`driver ${vulkanAdapterDriverVersion()}, vendor ${vulkanAdapterVendorId()}, device ${vulkanAdapterDeviceId()}, ` +
		`dEQP level ${deqpLevel()}`);
	vulkanAndroidDoorSetup(format);
	return vulkanAndroidSurfaceAdopt(surface, w, h);
}

function onVulkan(): boolean { return choice == Choice.Vulkan; }

@exportName("voidPlatformSurfaceCreate")
export function platformSurfaceCreate(native: Readonly<Ptr<void>> | null, w: int32, h: int32): Ptr<void> | null {
	if (choice == Choice.VulkanPending) { return firstVulkanSurface(native, w, h); }
	return onVulkan() ? voidAndroidVkPlatformSurfaceCreate(native, w, h) : voidAndroidGlesPlatformSurfaceCreate(native, w, h);
}

@exportName("voidPlatformSurfaceResize")
export function platformSurfaceResize(surface: Ptr<void> | null, w: int32, h: int32): void {
	if (onVulkan()) { voidAndroidVkPlatformSurfaceResize(surface, w, h); } else { voidAndroidGlesPlatformSurfaceResize(surface, w, h); }
}

@exportName("voidPlatformSurfaceReady")
export function platformSurfaceReady(surface: Ptr<void> | null): int32 {
	return onVulkan() ? voidAndroidVkPlatformSurfaceReady(surface) : voidAndroidGlesPlatformSurfaceReady(surface);
}

@exportName("voidPlatformSurfaceAcquire")
export function platformSurfaceAcquire(surface: Ptr<void> | null): int32 {
	return onVulkan() ? voidAndroidVkPlatformSurfaceAcquire(surface) : voidAndroidGlesPlatformSurfaceAcquire(surface);
}

@exportName("voidPlatformSurfacePresent")
export function platformSurfacePresent(surface: Ptr<void> | null): int32 {
	return onVulkan() ? voidAndroidVkPlatformSurfacePresent(surface) : voidAndroidGlesPlatformSurfacePresent(surface);
}

@exportName("voidPlatformSurfaceDestroy")
export function platformSurfaceDestroy(surface: Ptr<void> | null): void {
	if (onVulkan()) { voidAndroidVkPlatformSurfaceDestroy(surface); } else { voidAndroidGlesPlatformSurfaceDestroy(surface); }
}

@exportName("voidEmbedLoseContext")
export function embedLoseContext(): void {
	if (onVulkan()) { voidAndroidVkEmbedLoseContext(); } else { voidAndroidGlesEmbedLoseContext(); }
}

@exportName("voidEmbedDetach")
export function embedDetach(): void {
	if (onVulkan()) { voidAndroidVkEmbedDetach(); } else { voidAndroidGlesEmbedDetach(); }
}

@exportName("voidGfxSetup")
export function gfxSetup(): void {
	if (onVulkan()) { voidAndroidVkGfxSetup(); } else { voidAndroidGlesGfxSetup(); }
}

@exportName("voidSwapchainWidth")
export function swapchainWidth(): int32 { return onVulkan() ? voidAndroidVkSwapchainWidth() : voidAndroidGlesSwapchainWidth(); }

@exportName("voidSwapchainHeight")
export function swapchainHeight(): int32 { return onVulkan() ? voidAndroidVkSwapchainHeight() : voidAndroidGlesSwapchainHeight(); }

@exportName("voidSwapchainSampleCount")
export function swapchainSampleCount(): int32 {
	return onVulkan() ? voidAndroidVkSwapchainSampleCount() : voidAndroidGlesSwapchainSampleCount();
}

@exportName("voidSwapchainRenderView")
export function swapchainRenderView(): Ptr<void> | null {
	return onVulkan() ? voidAndroidVkSwapchainRenderView() : voidAndroidGlesSwapchainRenderView();
}

@exportName("voidSwapchainResolveView")
export function swapchainResolveView(): Ptr<void> | null {
	return onVulkan() ? voidAndroidVkSwapchainResolveView() : voidAndroidGlesSwapchainResolveView();
}

@exportName("voidSwapchainDepthStencilView")
export function swapchainDepthStencilView(): Ptr<void> | null {
	return onVulkan() ? voidAndroidVkSwapchainDepthStencilView() : voidAndroidGlesSwapchainDepthStencilView();
}

@exportName("voidDriverPresent")
export function driverPresent(): void {
	if (onVulkan()) { voidAndroidVkDriverPresent(); } else { voidAndroidGlesDriverPresent(); }
}
