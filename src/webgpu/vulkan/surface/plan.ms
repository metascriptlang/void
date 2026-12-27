import { formatInfo, imageUsageBits } from "../conv";
import { quarterTurn } from "../turn";
import { GPUTextureFormat, stop } from "../../types.ms";

export type PresentMode = "fifo" | "fifo-relaxed" | "immediate" | "mailbox";

export enum SurfaceError {
	Outdated,
	Lost,
	ZeroExtent,
	OutOfMemory,
	DeviceLost,
}

@include("vulkan/vulkan_core.h");
export extern const PRESENT_IMMEDIATE: uint32 from "VK_PRESENT_MODE_IMMEDIATE_KHR";
export extern const PRESENT_MAILBOX: uint32 from "VK_PRESENT_MODE_MAILBOX_KHR";
export extern const PRESENT_FIFO: uint32 from "VK_PRESENT_MODE_FIFO_KHR";
export extern const PRESENT_FIFO_RELAXED: uint32 from "VK_PRESENT_MODE_FIFO_RELAXED_KHR";

export extern const TRANSFORM_IDENTITY: uint32 from "VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR";
export extern const TRANSFORM_ROTATE_90: uint32 from "VK_SURFACE_TRANSFORM_ROTATE_90_BIT_KHR";
export extern const TRANSFORM_ROTATE_180: uint32 from "VK_SURFACE_TRANSFORM_ROTATE_180_BIT_KHR";
export extern const TRANSFORM_ROTATE_270: uint32 from "VK_SURFACE_TRANSFORM_ROTATE_270_BIT_KHR";

export extern const ALPHA_OPAQUE: uint32 from "VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR";
export extern const ALPHA_PRE_MULTIPLIED: uint32 from "VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR";
export extern const ALPHA_POST_MULTIPLIED: uint32 from "VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR";
export extern const ALPHA_INHERIT: uint32 from "VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR";

export const UNDEFINED_EXTENT: uint32 = 0xFFFFFFFF;
export extern const COLOR_SPACE_SRGB_NONLINEAR: uint32 from "VK_COLOR_SPACE_SRGB_NONLINEAR_KHR";

export struct SurfaceCaps {
	minImages: uint32;
	maxImages: uint32;
	currentWidth: uint32;
	currentHeight: uint32;
	minWidth: uint32;
	minHeight: uint32;
	maxWidth: uint32;
	maxHeight: uint32;
	currentTransform: uint32;
	transforms: uint32;
	compositeAlpha: uint32;
	usage: uint32;
}

export struct SurfaceFormat {
	native: int32;
	colorSpace: uint32;
}

export struct SurfaceInfo {
	caps: SurfaceCaps;
	formats: Vec<SurfaceFormat>;
	presentModes: Vec<uint32>;
}

export struct SurfaceConfig {
	format: GPUTextureFormat;
	usage: int32;
	width: int32;
	height: int32;
	presentMode: PresentMode;
}

export struct SwapchainPlan {
	format: GPUTextureFormat;
	native: int32;
	colorSpace: uint32;
	width: uint32;
	height: uint32;
	imageCount: uint32;
	usage: uint32;
	preTransform: uint32;
	rotation: int32;
	compositeAlpha: uint32;
	presentMode: uint32;
}

function swappedOrder(format: GPUTextureFormat): GPUTextureFormat {
	const value: string = format;
	return match (value) {
		"rgba8unorm" => "bgra8unorm",
		"bgra8unorm" => "rgba8unorm",
		"rgba8unorm-srgb" => "bgra8unorm-srgb",
		"bgra8unorm-srgb" => "rgba8unorm-srgb",
		_ => {
			stop(
				`GPUCanvasConfiguration.format '${value}' is not a swapchain format: use ` +
					"rgba8unorm, bgra8unorm or their -srgb forms",
			);
		},
	};
}

function listed(formats: Readonly<Span<SurfaceFormat>>, native: int32): boolean {
	for (const entry of formats) {
		if (entry.native == native && entry.colorSpace == COLOR_SPACE_SRGB_NONLINEAR) {
			return true;
		}
	}
	return false;
}

export function chooseFormat(
	formats: Readonly<Span<SurfaceFormat>>,
	wanted: GPUTextureFormat,
): GPUTextureFormat {
	const member = "GPUCanvasConfiguration.format";
	const other = swappedOrder(wanted);
	if (listed(formats, formatInfo(wanted, 0).native)) { return wanted; }
	if (listed(formats, formatInfo(other, 0).native)) { return other; }
	const value: string = wanted;
	stop(
		`${member} '${value}' is not supported by the surface, nor is its swapped channel order`,
	);
}

function presentModeCode(mode: PresentMode): uint32 {
	const value: string = mode;
	return match (value) {
		"immediate" => PRESENT_IMMEDIATE,
		"mailbox" => PRESENT_MAILBOX,
		"fifo-relaxed" => PRESENT_FIFO_RELAXED,
		"fifo" => PRESENT_FIFO,
		_ => { stop(`present mode '${value}' is not supported`); },
	};
}

export function choosePresentMode(modes: Readonly<Span<uint32>>, wanted: PresentMode): uint32 {
	const fallbacks: uint32[4] = [
		PRESENT_IMMEDIATE,
		PRESENT_MAILBOX,
		PRESENT_FIFO_RELAXED,
		PRESENT_FIFO,
	];
	const target = presentModeCode(wanted);
	let index: int32 = 0;
	while (fallbacks[index] != target) { index++; }
	while (index < 4) {
		for (const mode of modes) {
			if (mode == fallbacks[index]) { return mode; }
		}
		index++;
	}
	stop("the surface lists no FIFO present mode, which every Vulkan surface must support");
}

export function chooseImageCount(caps: SurfaceCaps, presentMode: uint32): uint32 {
	let count: uint32 = presentMode == PRESENT_MAILBOX ? 3 : 2;
	if (count < caps.minImages) { count = caps.minImages; }
	if (caps.maxImages != 0 && count > caps.maxImages) { count = caps.maxImages; }
	return count;
}

export function chooseCompositeAlpha(supported: uint32): uint32 {
	const order: uint32[4] = [
		ALPHA_OPAQUE,
		ALPHA_PRE_MULTIPLIED,
		ALPHA_POST_MULTIPLIED,
		ALPHA_INHERIT,
	];
	for (const alpha of order) {
		if ((supported & alpha) != 0) { return alpha; }
	}
	stop(`the surface supports no composite alpha mode (flags ${supported})`);
}

export function rotationDegrees(transform: uint32): int32 {
	return match (transform) {
		TRANSFORM_ROTATE_90 => 90,
		TRANSFORM_ROTATE_180 => 180,
		TRANSFORM_ROTATE_270 => 270,
		_ => 0,
	};
}

function preTransformOf(caps: SurfaceCaps): uint32 {
	const current = caps.currentTransform;
	if (rotationDegrees(current) != 0 && (caps.transforms & current) != 0) { return current; }
	if ((caps.transforms & TRANSFORM_IDENTITY) == 0) {
		stop(
			`the surface supports neither its current transform ${current} as a rotation nor the ` +
				`identity (transforms ${caps.transforms})`,
		);
	}
	return TRANSFORM_IDENTITY;
}

struct Extent {
	width: uint32;
	height: uint32;
}

function clamp(value: uint32, low: uint32, high: uint32): uint32 {
	return value < low ? low : (value > high ? high : value);
}

function chooseExtent(caps: SurfaceCaps, width: uint32, height: uint32): Extent {
	const fits = width >= caps.minWidth &&
		width <= caps.maxWidth &&
		height >= caps.minHeight &&
		height <= caps.maxHeight;
	if (fits) { return { width: width, height: height }; }
	if (caps.currentWidth != UNDEFINED_EXTENT) {
		return { width: caps.currentWidth, height: caps.currentHeight };
	}
	return {
		width: clamp(width, caps.minWidth, caps.maxWidth),
		height: clamp(height, caps.minHeight, caps.maxHeight),
	};
}

export function planSwapchain(
	info: SurfaceInfo,
	config: SurfaceConfig,
): Result<SwapchainPlan, SurfaceError> {
	const caps = info.caps;
	const format = chooseFormat(info.formats, config.format);
	const usage = imageUsageBits(config.usage, false);
	if ((usage & ~caps.usage) != 0) {
		stop(
			`GPUCanvasConfiguration.usage ${config.usage} needs image usage ${usage}, beyond the ` +
				`surface's ${caps.usage}`,
		);
	}
	const preTransform = preTransformOf(caps);
	const upright = chooseExtent(caps, config.width as uint32, config.height as uint32);
	if (upright.width == 0 || upright.height == 0) { return Result.err(SurfaceError.ZeroExtent); }
	const rotation = rotationDegrees(preTransform);
	const sideways = quarterTurn(rotation);
	const presentMode = choosePresentMode(info.presentModes, config.presentMode);
	return Result.ok({
		format: format,
		native: formatInfo(format, 0).native,
		colorSpace: COLOR_SPACE_SRGB_NONLINEAR,
		width: sideways ? upright.height : upright.width,
		height: sideways ? upright.width : upright.height,
		imageCount: chooseImageCount(caps, presentMode),
		usage: usage,
		preTransform: preTransform,
		rotation: rotation,
		compositeAlpha: chooseCompositeAlpha(caps.compositeAlpha),
		presentMode: presentMode,
	});
}
