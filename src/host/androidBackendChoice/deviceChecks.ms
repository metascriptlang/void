// What Flutter Impeller asks of an Android device before it trusts its Vulkan, answered with the
// check that refused it (flutter @6c7c938, engine/src/flutter): shell/platform/android/flutter_main.cc:268-299,
// android_context_dynamic_impeller.cc:96-155, impeller/renderer/backend/vulkan/driver_info_vk.cc:378-440.

@include("sys/system_properties.h");
@include("../viewsPlatform.h");

import { exists, readDirNames } from "std/fs";
import {
	vulkanAdapterApiVersion,
	vulkanAdapterDeviceId,
	vulkanAdapterDriverVersion,
	vulkanAdapterName,
	vulkanAdapterVendorId,
} from "../../webgpu/vulkan/vulkan.h";

extern struct prop_info;
extern function propertyRead(name: cstring, value: Ptr<uint8>): int32 from "__system_property_get";
extern function androidGlesBoundsReads(): int32;
extern function propertyFind(name: cstring): Readonly<Ptr<prop_info>> | null from "__system_property_find";

const PROP_VALUE_MAX: int32 = 92;
const MINIMUM_API_LEVEL: int32 = 29;
const MINIMUM_MEDIATEK_VENDOR_API_LEVEL: int32 = 31;
const VENDOR_ARM: uint32 = 0x13B5;
const VENDOR_IMG_TEC: uint32 = 0x1010;
const VENDOR_HUAWEI: uint32 = 0x19E5;
const VENDOR_SAMSUNG: uint32 = 0x144D;
const PIXEL10_DEVICE_ID: uint32 = 0x71061212;
const PIXEL10_MIN_DRIVER_VERSION: uint32 = 6794074;

export function property(name: string): string {
	let value: Vec<uint8> = new Array(PROP_VALUE_MAX);
	propertyRead(name as cstring, value[0..PROP_VALUE_MAX] as Ptr<uint8>);
	let text = "";
	for (const byte of value) {
		if (byte == 0) { break; }
		text += String.fromCharCode(byte);
	}
	return text;
}

export function apiMajor(api: uint32): uint32 { return (api >> 22) & 0x7F; }
export function apiMinor(api: uint32): uint32 { return (api >> 12) & 0x3FF; }
export function apiPatch(api: uint32): uint32 { return api & 0xFFF; }

// flutter_main.cc:268-299 and android_context_dynamic_impeller.cc:96-155; "" lets Vulkan be tried.
// An emulator whose GLES has no bounded buffer reads keeps Vulkan, the one Void can draw with there.
export function platformRefusal(): string {
	const apiLevel = Number(property("ro.build.version.sdk")) as int32;
	if (apiLevel < MINIMUM_API_LEVEL) { return `check 1: Android API level ${apiLevel} is below ${MINIMUM_API_LEVEL}`; }
	if (property("ro.hardware.egl") == "VIVANTE") { return "check 1: ro.hardware.egl is VIVANTE"; }
	const emulator = emulatorSign();
	if (emulator != "" && androidGlesBoundsReads() != 0) { return `check 2: emulator, ${emulator}`; }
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

function emulatorSign(): string {
	const hardware = property("ro.hardware");
	if (hardware == "goldfish" || hardware == "ranchu" || hardware == "qemu") { return `ro.hardware=${hardware}`; }
	const model = property("ro.product.model");
	if (model.includes("gphone")) { return `ro.product.model=${model}`; }
	return exists("/dev/qemu_pipe") ? "/dev/qemu_pipe exists" : "";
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
export function badDriver(): string {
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
export function deqpLevel(): string {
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
