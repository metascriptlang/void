import {
	vulkanSurfaceCapability,
	vulkanSurfaceDestroy,
	vulkanSurfaceFormat,
	vulkanSurfaceFormatCount,
	vulkanSurfacePresentMode,
	vulkanSurfacePresentModeCount,
	vulkanSurfaceQuery,
	vulkanSwapchainAcquire,
	vulkanSwapchainCreate,
	vulkanSwapchainDestroy,
	vulkanSwapchainImage,
	vulkanSwapchainImageCount,
	vulkanSwapchainPresent,
	vulkanSwapchainPresentSemaphore,
	vulkanSwapchainView,
} from "../vulkan.h";
import {
	ResourceError,
	VULKAN_OK,
	VULKAN_OUT_OF_DATE,
	VULKAN_SUBOPTIMAL,
	VULKAN_SURFACE_LOST,
	failure,
	stopOnVulkan,
} from "../status";
import {
	SurfaceConfig,
	SurfaceError,
	SurfaceInfo,
	SwapchainPlan,
	UNDEFINED_EXTENT,
	planSwapchain,
} from "./plan";

// VULKAN_SURFACE_* of vulkan.h, in its order.
enum SurfaceCapability {
	MinImages,
	MaxImages,
	CurrentWidth,
	CurrentHeight,
	MinWidth,
	MinHeight,
	MaxWidth,
	MaxHeight,
	CurrentTransform,
	Transforms,
	CompositeAlpha,
	Usage,
}

export struct SwapchainImage {
	image: uint64;
	view: uint64;
}

export struct Swapchain {
	surface: uint64;
	config: SurfaceConfig;
	plan: SwapchainPlan;
	images: Vec<SwapchainImage>;
	current: int32;
}

function surfaceFailure(code: int32): SurfaceError {
	if (code == VULKAN_OUT_OF_DATE) { return SurfaceError.Outdated; }
	if (code == VULKAN_SURFACE_LOST) { return SurfaceError.Lost; }
	return match (failure(code)) {
		ResourceError.OutOfMemory => SurfaceError.OutOfMemory,
		ResourceError.DeviceLost => SurfaceError.DeviceLost,
	};
}

function surfaceChecked(code: int32): Result<void, SurfaceError> {
	if (code != VULKAN_OK) { return Result.err(surfaceFailure(code)); }
	return Result.ok(null);
}

function capability(surface: uint64, field: SurfaceCapability): uint32 {
	return vulkanSurfaceCapability(surface, field as int32);
}

export function querySurface(surface: uint64): Result<SurfaceInfo, SurfaceError> {
	try surfaceChecked(vulkanSurfaceQuery(surface));
	let info: SurfaceInfo = {
		caps: {
			minImages: capability(surface, SurfaceCapability.MinImages),
			maxImages: capability(surface, SurfaceCapability.MaxImages),
			currentWidth: capability(surface, SurfaceCapability.CurrentWidth),
			currentHeight: capability(surface, SurfaceCapability.CurrentHeight),
			minWidth: capability(surface, SurfaceCapability.MinWidth),
			minHeight: capability(surface, SurfaceCapability.MinHeight),
			maxWidth: capability(surface, SurfaceCapability.MaxWidth),
			maxHeight: capability(surface, SurfaceCapability.MaxHeight),
			currentTransform: capability(surface, SurfaceCapability.CurrentTransform),
			transforms: capability(surface, SurfaceCapability.Transforms),
			compositeAlpha: capability(surface, SurfaceCapability.CompositeAlpha),
			usage: capability(surface, SurfaceCapability.Usage),
		},
		formats: [],
		presentModes: [],
	};
	for (let i: int32 = 0; i < vulkanSurfaceFormatCount(surface); i++) {
		let native: int32 = 0;
		let colorSpace: uint32 = 0;
		try surfaceChecked(vulkanSurfaceFormat(surface, i, native, colorSpace));
		info.formats.push({ native: native, colorSpace: colorSpace });
	}
	for (let i: int32 = 0; i < vulkanSurfacePresentModeCount(surface); i++) {
		info.presentModes.push(vulkanSurfacePresentMode(surface, i));
	}
	return Result.ok(info);
}

export function newSwapchain(surface: uint64, config: SurfaceConfig): Swapchain {
	return {
		surface: surface,
		config: config,
		plan: {
			format: config.format,
			native: 0,
			colorSpace: 0,
			width: 0,
			height: 0,
			imageCount: 0,
			usage: 0,
			preTransform: 0,
			rotation: 0,
			compositeAlpha: 0,
			presentMode: 0,
		},
		images: [],
		current: -1,
	};
}

function dropImages(ref chain: Swapchain): void {
	chain.images.length = 0;
	chain.current = -1;
}

export function configureSurface(ref chain: Swapchain): Result<void, SurfaceError> {
	const info = try querySurface(chain.surface);
	const plan = try planSwapchain(info, chain.config);
	dropImages(chain);
	try surfaceChecked(vulkanSwapchainCreate(
		chain.surface,
		plan.native,
		plan.colorSpace,
		plan.width,
		plan.height,
		plan.imageCount,
		plan.usage,
		plan.preTransform,
		plan.compositeAlpha,
		plan.presentMode,
	));
	chain.plan = plan;
	for (let i: uint32 = 0; i < vulkanSwapchainImageCount(chain.surface); i++) {
		chain.images.push({ image: vulkanSwapchainImage(chain.surface, i), view: vulkanSwapchainView(chain.surface, i) });
	}
	return Result.ok(null);
}

export function extentChanged(chain: Swapchain): Result<boolean, SurfaceError> {
	const info = try querySurface(chain.surface);
	if (info.caps.currentWidth == UNDEFINED_EXTENT) { return Result.ok(false); }
	const plan = try planSwapchain(info, chain.config);
	return Result.ok(plan.width != chain.plan.width || plan.height != chain.plan.height);
}

function acquireOnce(ref chain: Swapchain, semaphore: uint64): int32 {
	let index: uint32 = 0;
	const code = vulkanSwapchainAcquire(chain.surface, semaphore, index);
	if (code == VULKAN_OK || code == VULKAN_SUBOPTIMAL) { chain.current = index as int32; }
	return code;
}

export function acquireImage(ref chain: Swapchain, semaphore: uint64): Result<SwapchainImage, SurfaceError> {
	let code = acquireOnce(chain, semaphore);
	if (code == VULKAN_OUT_OF_DATE) {
		try configureSurface(chain);
		code = acquireOnce(chain, semaphore);
	}
	if (code == VULKAN_OK || code == VULKAN_SUBOPTIMAL) { return Result.ok(chain.images[chain.current]); }
	return Result.err(surfaceFailure(code));
}

export function presentSemaphore(chain: Swapchain): uint64 {
	const semaphore = vulkanSwapchainPresentSemaphore(chain.surface);
	if (semaphore == 0) { stopOnVulkan(); }
	return semaphore;
}

export function present(ref chain: Swapchain): Result<void, SurfaceError> {
	const code = vulkanSwapchainPresent(chain.surface);
	chain.current = -1;
	if (code == VULKAN_OK || code == VULKAN_SUBOPTIMAL) { return Result.ok(null); }
	return Result.err(surfaceFailure(code));
}

export function releaseSwapchain(ref chain: Swapchain): Result<void, SurfaceError> {
	if (chain.images.length == 0) { return Result.ok(null); }
	dropImages(chain);
	return surfaceChecked(vulkanSwapchainDestroy(chain.surface));
}

export function releaseSurface(ref chain: Swapchain): Result<void, SurfaceError> {
	dropImages(chain);
	const surface = chain.surface;
	chain.surface = 0;
	return surfaceChecked(vulkanSurfaceDestroy(surface));
}
