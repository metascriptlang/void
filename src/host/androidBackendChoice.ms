// Android with both backends: Vulkan unless a check of Flutter Impeller's selection says GLES,
// decided once per process before the first surface and never switched after it. References
// (flutter @6c7c938, engine/src/flutter): shell/platform/android/flutter_main.cc:268-299,
// android_context_dynamic_impeller.cc:96-155, impeller/renderer/backend/vulkan/driver_info_vk.cc:378-440.

@include("viewsPlatform.h");
@include("../platform/swapchain.h");
@include("sys/system_properties.h");
@include("android/log.h");

import { exists, readDirNames } from "std/fs";
import { chooseBackend } from "../webgpu/vulkanOrGl/backend.ms";
import {
	vulkanAdapterApiVersion,
	vulkanAdapterDeviceId,
	vulkanAdapterDriverVersion,
	vulkanAdapterName,
	vulkanAdapterVendorId,
} from "../webgpu/vulkan/vulkan.h";

extern struct prop_info;
extern function propertyRead(name: cstring, value: Ptr<uint8>): int32 from "__system_property_get";
extern function propertyFind(name: cstring): Readonly<Ptr<prop_info>> | null from "__system_property_find";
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
extern function voidAndroidGlesPlatformSurfacePresent(surface: Ptr<void> | null): void;
extern function voidAndroidGlesPlatformSurfaceDestroy(surface: Ptr<void> | null): void;
extern function voidAndroidGlesEmbedLoseContext(): void;
extern function voidAndroidGlesEmbedDetach(): void;
extern function voidAndroidGlesGfxSetup(): void;
extern function voidAndroidGlesSwapchainWidth(): int32;
extern function voidAndroidGlesSwapchainHeight(): int32;
extern function voidAndroidGlesSwapchainSampleCount(): int32;
extern function voidAndroidGlesSwapchainRotation(): int32;
extern function voidAndroidGlesSwapchainRenderView(): Ptr<void> | null;
extern function voidAndroidGlesSwapchainResolveView(): Ptr<void> | null;
extern function voidAndroidGlesSwapchainDepthStencilView(): Ptr<void> | null;
extern function voidAndroidGlesDriverPresent(): void;

extern function voidAndroidVkPlatformDeviceEnsure(): void;
extern function voidAndroidVkPlatformSurfaceCreate(native: Readonly<Ptr<void>> | null, w: int32, h: int32): Ptr<void> | null;
extern function voidAndroidVkPlatformSurfaceResize(surface: Ptr<void> | null, w: int32, h: int32): void;
extern function voidAndroidVkPlatformSurfaceReady(surface: Ptr<void> | null): int32;
extern function voidAndroidVkPlatformSurfaceAcquire(surface: Ptr<void> | null): int32;
extern function voidAndroidVkPlatformSurfacePresent(surface: Ptr<void> | null): void;
extern function voidAndroidVkPlatformSurfaceDestroy(surface: Ptr<void> | null): void;
extern function voidAndroidVkEmbedLoseContext(): void;
extern function voidAndroidVkEmbedDetach(): void;
extern function voidAndroidVkGfxSetup(): void;
extern function voidAndroidVkSwapchainWidth(): int32;
extern function voidAndroidVkSwapchainHeight(): int32;
extern function voidAndroidVkSwapchainSampleCount(): int32;
extern function voidAndroidVkSwapchainRotation(): int32;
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
const PROP_VALUE_MAX: int32 = 92;
const MINIMUM_API_LEVEL: int32 = 29;
const MINIMUM_MEDIATEK_VENDOR_API_LEVEL: int32 = 31;
const VENDOR_ARM: uint32 = 0x13B5;
const VENDOR_IMG_TEC: uint32 = 0x1010;
const VENDOR_HUAWEI: uint32 = 0x19E5;
const VENDOR_SAMSUNG: uint32 = 0x144D;
const PIXEL10_DEVICE_ID: uint32 = 0x71061212;
const PIXEL10_MIN_DRIVER_VERSION: uint32 = 6794074;

let choice: Choice = Choice.Open;
let forcedVulkan: boolean = false;

function say(line: string): void {
	androidLog(ANDROID_LOG_INFO, "Void" as cstring, line as cstring);
}

@noinline function fail(message: string): never {
	voidFail("%s" as cstring, message as cstring);
}

function property(name: string): string {
	let value: Vec<uint8> = new Array(PROP_VALUE_MAX);
	propertyRead(name as cstring, value[0..PROP_VALUE_MAX] as Ptr<uint8>);
	let text = "";
	for (const byte of value) {
		if (byte == 0) { break; }
		text += String.fromCharCode(byte);
	}
	return text;
}

function apiMajor(api: uint32): uint32 { return (api >> 22) & 0x7F; }
function apiMinor(api: uint32): uint32 { return (api >> 12) & 0x3FF; }
function apiPatch(api: uint32): uint32 { return api & 0xFFF; }

// flutter_main.cc:268-299 and android_context_dynamic_impeller.cc:96-155; "" lets Vulkan be tried.
function platformRefusal(): string {
	const apiLevel = Number(property("ro.build.version.sdk")) as int32;
	if (apiLevel < MINIMUM_API_LEVEL) { return `check 1: Android API level ${apiLevel} is below ${MINIMUM_API_LEVEL}`; }
	if (property("ro.hardware.egl") == "VIVANTE") { return "check 1: ro.hardware.egl is VIVANTE"; }
	const hardware = property("ro.hardware");
	if (hardware == "goldfish" || hardware == "ranchu" || hardware == "qemu") {
		return `check 2: emulator, ro.hardware=${hardware}`;
	}
	const model = property("ro.product.model");
	if (model.includes("gphone")) { return `check 2: emulator, ro.product.model=${model}`; }
	if (exists("/dev/qemu_pipe")) { return "check 2: emulator, /dev/qemu_pipe exists"; }
	if (property("ro.com.google.clientidbase") == "android-huawei") {
		return "check 2: Huawei, ro.com.google.clientidbase=android-huawei";
	}
	const vendorSdk = property("ro.vendor.build.version.sdk");
	const vendorApiLevel = vendorSdk != "" ? Number(vendorSdk) as int32 : apiLevel;
	if (vendorApiLevel < MINIMUM_MEDIATEK_VENDOR_API_LEVEL &&
		propertyFind("ro.vendor.mediatek.platform" as cstring) != null) {
		return `check 2: MediaTek ${property("ro.vendor.mediatek.platform")} with vendor API level ${vendorApiLevel}, ` +
			`below ${MINIMUM_MEDIATEK_VENDOR_API_LEVEL}`;
	}
	const board = property("ro.product.board");
	if (badSocs().includes(board)) { return `check 2: known bad SoC, ro.product.board=${board}`; }
	return "";
}

function badSocs(): string[] {
	return [
		"exynos7870", "exynos7880", "exynos7872", "exynos7884", "exynos7885", "exynos7904",
		"exynos8890", "exynos8895", "exynos9609", "exynos9610", "exynos9611", "exynos9810",
		"exynos9820", "exynos9825", "rk30sdk",
	];
}

// kAdrenoVersions keys whose AdrenoGPU is at most kAdreno650 (driver_info_vk.h enum order).
function badAdrenos(): string[] {
	return [
		"504", "505", "506", "508", "509", "510", "512", "530", "540", "605", "608", "610", "612",
		"613", "615", "616", "618", "619L", "619", "620", "630", "640", "642L", "642", "643L", "644",
		"650",
	];
}

function qualcomm(vendor: uint32): boolean {
	return vendor == 0x168C || vendor == 0x17CB || vendor == 0x1969 || vendor == 0x5143;
}

function maliG72(name: string): boolean {
	const at = name.indexOf("Mali-");
	if (at < 0) { return false; }
	const rest = name.slice(at + 5);
	let end = rest.length;
	for (const stop of ["-", " "]) {
		const found = rest.indexOf(stop);
		if (found >= 0 && found < end) { end = found; }
	}
	return rest.slice(0, end) == "G72";
}

function powerVrBeforeCxt(name: string): boolean {
	for (const series of ["BXE", "BXM", "BXS", "BXT", "CXT", "DXT"]) {
		if (name.includes(series)) { return series != "CXT" && series != "DXT"; }
	}
	return true;
}

// DriverInfoVK::IsKnownBadDriver on the adapter vulkanAdapterSelect chose; "" when none applies.
function badDriver(): string {
	const vendor: uint32 = vulkanAdapterVendorId();
	const name = vulkanAdapterName() as string;
	const driver: uint32 = vulkanAdapterDriverVersion();
	const api: uint32 = vulkanAdapterApiVersion();
	if (vendor == VENDOR_IMG_TEC && vulkanAdapterDeviceId() == PIXEL10_DEVICE_ID && driver < PIXEL10_MIN_DRIVER_VERSION) {
		return `check 4: Pixel 10 PowerVR driver ${driver} is below ${PIXEL10_MIN_DRIVER_VERSION}`;
	}
	const adreno = name.indexOf("Adreno (TM) ");
	if (qualcomm(vendor) && adreno >= 0 && badAdrenos().includes(name.slice(adreno + 12))) {
		return `check 4: ${name} is Adreno 650 or older`;
	}
	if (vendor == VENDOR_ARM && maliG72(name)) { return `check 4: ${name} is a Mali-G72`; }
	if (vendor == VENDOR_HUAWEI) { return `check 4: ${name} is a Huawei GPU`; }
	if (vendor == VENDOR_SAMSUNG) {
		if (apiMajor(api) > 1 || apiMinor(api) >= 3) { return ""; }
		return `check 4: Samsung ${name} supports Vulkan ${apiMajor(api)}.${apiMinor(api)}, below 1.3`;
	}
	if (vendor == VENDOR_IMG_TEC && powerVrBeforeCxt(name)) { return `check 4: PowerVR ${name} is older than the CXT series`; }
	return "";
}

// The date of the android.software.vulkan.deqp.level feature the device declares, for the log only.
function deqpLevel(): string {
	const prefix = "android.software.vulkan.deqp.level-";
	let level = "unknown";
	for (const directory of ["/vendor/etc/permissions", "/system/etc/permissions", "/odm/etc/permissions"]) {
		const names = readDirNames(directory);
		if (!names.ok) { continue; }
		for (const name of names.value) {
			if (name.startsWith(prefix)) { level = name.slice(prefix.length, prefix.length + 10); }
		}
	}
	return level;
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
export function platformSurfacePresent(surface: Ptr<void> | null): void {
	if (onVulkan()) { voidAndroidVkPlatformSurfacePresent(surface); } else { voidAndroidGlesPlatformSurfacePresent(surface); }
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

@exportName("voidSwapchainRotation")
export function swapchainRotation(): int32 { return onVulkan() ? voidAndroidVkSwapchainRotation() : voidAndroidGlesSwapchainRotation(); }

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
