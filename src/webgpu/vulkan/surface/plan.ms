import { formatInfo, imageUsageBits } from "../conv";
import { GPUTextureFormat, stop } from "../../types.ms";

export type PresentMode = "fifo" | "fifo-relaxed" | "immediate" | "mailbox";

export enum SurfaceError {
	Outdated,
	Lost,
	ZeroExtent,
	OutOfMemory,
	DeviceLost,
}

export const PRESENT_IMMEDIATE: uint32 = 0;
export const PRESENT_MAILBOX: uint32 = 1;
export const PRESENT_FIFO: uint32 = 2;
export const PRESENT_FIFO_RELAXED: uint32 = 3;

export const TRANSFORM_IDENTITY: uint32 = 0x1;
export const TRANSFORM_ROTATE_90: uint32 = 0x2;
export const TRANSFORM_ROTATE_180: uint32 = 0x4;
export const TRANSFORM_ROTATE_270: uint32 = 0x8;

export const ALPHA_OPAQUE: uint32 = 0x1;
export const ALPHA_PRE_MULTIPLIED: uint32 = 0x2;
export const ALPHA_POST_MULTIPLIED: uint32 = 0x4;
export const ALPHA_INHERIT: uint32 = 0x8;

export const UNDEFINED_EXTENT: uint32 = 0xFFFFFFFF;
export const COLOR_SPACE_SRGB_NONLINEAR: uint32 = 0;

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
	if (format == "rgba8unorm") { return "bgra8unorm"; }
	if (format == "bgra8unorm") { return "rgba8unorm"; }
	if (format == "rgba8unorm-srgb") { return "bgra8unorm-srgb"; }
	if (format == "bgra8unorm-srgb") { return "rgba8unorm-srgb"; }
	const value: string = format;
	stop(`GPUCanvasConfiguration.format '${value}' is not a swapchain format: use rgba8unorm, bgra8unorm or their -srgb forms`);
}

function listed(formats: Readonly<Span<SurfaceFormat>>, native: int32): boolean {
	for (const entry of formats) {
		if (entry.native == native && entry.colorSpace == COLOR_SPACE_SRGB_NONLINEAR) { return true; }
	}
	return false;
}

export function chooseFormat(formats: Readonly<Span<SurfaceFormat>>, wanted: GPUTextureFormat): GPUTextureFormat {
	const other = swappedOrder(wanted);
	if (listed(formats, formatInfo(wanted, 0, "GPUCanvasConfiguration.format").native)) { return wanted; }
	if (listed(formats, formatInfo(other, 0, "GPUCanvasConfiguration.format").native)) { return other; }
	const value: string = wanted;
	stop(`GPUCanvasConfiguration.format '${value}' is not supported by the surface, nor is its swapped channel order`);
}

function presentModeCode(mode: PresentMode): uint32 {
	const value: string = mode;
	const code = match (value) {
		"immediate" => PRESENT_IMMEDIATE as int32,
		"mailbox" => PRESENT_MAILBOX as int32,
		"fifo-relaxed" => PRESENT_FIFO_RELAXED as int32,
		"fifo" => PRESENT_FIFO as int32,
		_ => { stop(`present mode '${value}' is not supported`); },
	};
	return code as uint32;
}

export function choosePresentMode(modes: Readonly<Span<uint32>>, wanted: PresentMode): uint32 {
	const fallbacks: uint32[4] = [PRESENT_IMMEDIATE, PRESENT_MAILBOX, PRESENT_FIFO_RELAXED, PRESENT_FIFO];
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

function clamp(value: uint32, low: uint32, high: uint32): uint32 {
	return value < low ? low : (value > high ? high : value);
}

export function chooseCompositeAlpha(supported: uint32): uint32 {
	const order: uint32[4] = [ALPHA_OPAQUE, ALPHA_PRE_MULTIPLIED, ALPHA_POST_MULTIPLIED, ALPHA_INHERIT];
	for (let i: int32 = 0; i < 4; i++) {
		if ((supported & order[i]) != 0) { return order[i]; }
	}
	stop(`the surface supports no composite alpha mode (flags ${supported})`);
}

export function rotationDegrees(transform: uint32): int32 {
	if (transform == TRANSFORM_ROTATE_90) { return 90; }
	if (transform == TRANSFORM_ROTATE_180) { return 180; }
	if (transform == TRANSFORM_ROTATE_270) { return 270; }
	return 0;
}

function preTransformOf(caps: SurfaceCaps): uint32 {
	const current = caps.currentTransform;
	const turn = current == TRANSFORM_ROTATE_90 || current == TRANSFORM_ROTATE_180 || current == TRANSFORM_ROTATE_270;
	if (turn && (caps.transforms & current) != 0) { return current; }
	if ((caps.transforms & TRANSFORM_IDENTITY) == 0) {
		stop(`the surface supports neither its current transform ${current} as a rotation nor the identity (transforms ${caps.transforms})`);
	}
	return TRANSFORM_IDENTITY;
}

export function planSwapchain(info: SurfaceInfo, config: SurfaceConfig): Result<SwapchainPlan, SurfaceError> {
	const caps = info.caps;
	const format = chooseFormat(info.formats, config.format);
	const usage = imageUsageBits(config.usage, false);
	if ((usage & ~caps.usage) != 0) {
		stop(`GPUCanvasConfiguration.usage ${config.usage} needs image usage ${usage}, beyond the surface's ${caps.usage}`);
	}
	const preTransform = preTransformOf(caps);
	let width = config.width as uint32;
	let height = config.height as uint32;
	const fits = width >= caps.minWidth && width <= caps.maxWidth && height >= caps.minHeight && height <= caps.maxHeight;
	if (!fits && caps.currentWidth == UNDEFINED_EXTENT) {
		width = clamp(width, caps.minWidth, caps.maxWidth);
		height = clamp(height, caps.minHeight, caps.maxHeight);
	} else if (!fits) {
		width = caps.currentWidth;
		height = caps.currentHeight;
	}
	if (width == 0 || height == 0) { return Result.err(SurfaceError.ZeroExtent); }
	if (preTransform == TRANSFORM_ROTATE_90 || preTransform == TRANSFORM_ROTATE_270) {
		const logicalWidth = width;
		width = height;
		height = logicalWidth;
	}
	const presentMode = choosePresentMode(info.presentModes, config.presentMode);
	return Result.ok({
		format: format,
		native: formatInfo(format, 0, "GPUCanvasConfiguration.format").native,
		colorSpace: COLOR_SPACE_SRGB_NONLINEAR,
		width: width,
		height: height,
		imageCount: chooseImageCount(caps, presentMode),
		usage: usage,
		preTransform: preTransform,
		rotation: rotationDegrees(preTransform),
		compositeAlpha: chooseCompositeAlpha(caps.compositeAlpha),
		presentMode: presentMode,
	});
}
