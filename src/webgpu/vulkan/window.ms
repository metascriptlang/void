import {
	acquireSemaphore,
	beginWindowFrame,
	endWindowFrame,
	imageAcquired,
	keepQuietPipelines,
	turnCanvas,
	takeWindowFrameMs,
	windowFrameUsed,
} from "./backend.ms";
import {
	Swapchain,
	SurfaceError,
	acquireImage,
	configureSurface,
	newSwapchain,
	present,
	presentSemaphore,
	releaseSurface,
} from "./surface";
import { quarterTurn } from "./turn";
import { cachedCanvas } from "../validate.ms";
import { GPUTextureUsage, stop } from "../types.ms";

@include("../../host/appWindow.h");
extern function voidPresentMode(): int32;

struct Screen {
	chain: Swapchain;
	stale: boolean;
	lost: boolean;
}

let screens: Vec<Screen> = [];
let frameOpen = false;
let holding: uint64 = 0;
let refused: uint64 = 0;

@noinline function stopOnSurface(call: string, error: SurfaceError): never {
	match (error) {
		SurfaceError.Outdated => stop(
			`vulkan window: ${call} found the swapchain out of date right after recreating it`,
		),
		SurfaceError.Lost => stop(
			`vulkan window: ${call} lost the surface; recreating it is not built`,
		),
		SurfaceError.ZeroExtent => stop(`vulkan window: ${call} met a zero extent`),
		SurfaceError.OutOfMemory => stop(`vulkan window: ${call} ran out of memory`),
		SurfaceError.DeviceLost => stop(
			`vulkan window: ${call} lost the device; recovering it is not built`,
		),
	};
}

function screenAt(surface: uint64, call: string): int32 {
	for (let i: int32 = 0; i < screens.length; i++) {
		if (screens[i].chain.surface == surface) { return i; }
	}
	stop(`vulkan window: ${call} on surface ${surface}, which voidVulkanSurfaceOpen did not open`);
}

// The frame is dropped and the next one tries again, as bgfx does (renderer_vk.cpp:10353-10364
// @fddd700).
function dropFrame(ref screen: Screen, call: string, error: SurfaceError): void {
	if (error == SurfaceError.Outdated) {
		screen.stale = true;
		return;
	}
	if (error == SurfaceError.ZeroExtent) { return; }
	when (android) {
		if (error == SurfaceError.Lost) {
			// Android took the window back; the host closes this surface and opens another.
			screen.lost = true;
			return;
		}
	}
	stopOnSurface(call, error);
}

function configured(ref screen: Screen, width: int32, height: int32): boolean {
	const config = screen.chain.config;
	if (
		screen.chain.images.length != 0 &&
		!screen.stale &&
		config.width == width &&
		config.height == height
	) {
		return true;
	}
	screen.chain.config.format = cachedCanvas().format;
	screen.chain.config.width = width;
	screen.chain.config.height = height;
	const result = configureSurface(screen.chain);
	if (!result.ok) {
		dropFrame(screen, "configureSurface", result.error);
		return false;
	}
	screen.stale = false;
	if (screen.chain.plan.format != screen.chain.config.format) {
		const offered: string = screen.chain.plan.format;
		const wanted: string = screen.chain.config.format;
		stop(
			`vulkan window: the surface offers '${offered}', not the canvas format '${wanted}' ` +
				"the door's pipelines are made for",
		);
	}
	return true;
}

@exportName("voidVulkanSurfaceOpen")
export function openSurface(surface: uint64): void {
	for (const screen of screens) {
		if (screen.chain.surface == surface) {
			stop(`vulkan window: surface ${surface} is already open`);
		}
	}
	screens.push({
		chain: newSwapchain(surface, {
			format: "bgra8unorm",
			usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) |
				(GPUTextureUsage.COPY_SRC as int32),
			width: 0,
			height: 0,
			presentMode: voidPresentMode() == 1 ? "immediate" : "fifo",
		}),
		stale: false,
		lost: false,
	});
}

@exportName("voidVulkanSurfaceAwait")
export function surfaceAwait(surface: uint64, width: int32, height: int32): int32 {
	if (holding == surface) { return 1; }
	if (holding != 0) {
		stop(
			`vulkan window: surface ${surface} awaits a frame while surface ${holding} holds an ` +
				"image",
		);
	}
	const at = screenAt(surface, "voidVulkanSurfaceAwait");
	if (screens[at].lost || width <= 0 || height <= 0 || !configured(screens[at], width, height)) {
		return 0;
	}
	keepQuietPipelines();
	if (frameOpen && windowFrameUsed()) { endUndrawnFrame(); }
	if (!frameOpen) {
		beginWindowFrame();
		frameOpen = true;
	}
	refused = 0;
	return 1;
}

function endUndrawnFrame(): void {
	endWindowFrame(0, 0);
	frameOpen = false;
}

// The image is taken at its first use, as ANGLE's deferred acquire takes it
// (SurfaceVk.cpp:1498-1510 @dd43f14), so a frame that draws nothing takes none. Whether this frame
// has one.
function imageHeld(ref screen: Screen): boolean {
	const surface = screen.chain.surface;
	if (holding == surface) { return true; }
	if (!frameOpen) {
		stop(
			`vulkan window: the swapchain image of surface ${surface} is asked for outside a frame`,
		);
	}
	if (refused == surface) { return false; }
	const image = acquireImage(screen.chain, acquireSemaphore());
	if (!image.ok) {
		refused = surface;
		dropFrame(screen, "acquireImage", image.error);
		return false;
	}
	imageAcquired();
	turnCanvas(screen.chain.plan.rotation);
	holding = surface;
	return true;
}

// Whether the frame's picture went to the screen.
@exportName("voidVulkanSurfacePresent")
export function surfacePresent(surface: uint64): int32 {
	const at = screenAt(surface, "voidVulkanSurfacePresent");
	if (holding != surface) {
		endUndrawnFrame();
		return 0;
	}
	endWindowFrame(
		screens[at].chain.images[screens[at].chain.current].image,
		presentSemaphore(screens[at].chain),
	);
	frameOpen = false;
	holding = 0;
	const presented = present(screens[at].chain);
	if (!presented.ok) {
		dropFrame(screens[at], "present", presented.error);
		return 0;
	}
	return 1;
}

@exportName("voidVulkanFrameMs")
export function frameMs(): float64 { return takeWindowFrameMs(); }

@exportName("voidVulkanSurfaceView")
export function surfaceView(surface: uint64): uint64 {
	const at = screenAt(surface, "voidVulkanSurfaceView");
	if (!imageHeld(screens[at])) { return 0; }
	return screens[at].chain.images[screens[at].chain.current].view;
}

@exportName("voidVulkanSurfaceWidth")
export function surfaceWidth(surface: uint64): int32 {
	const at = screenAt(surface, "voidVulkanSurfaceWidth");
	if (!imageHeld(screens[at])) { return 0; }
	const plan = screens[at].chain.plan;
	return (quarterTurn(plan.rotation) ? plan.height : plan.width) as int32;
}

@exportName("voidVulkanSurfaceHeight")
export function surfaceHeight(surface: uint64): int32 {
	const at = screenAt(surface, "voidVulkanSurfaceHeight");
	if (!imageHeld(screens[at])) { return 0; }
	const plan = screens[at].chain.plan;
	return (quarterTurn(plan.rotation) ? plan.width : plan.height) as int32;
}

@exportName("voidVulkanSurfaceClose")
export function closeSurface(surface: uint64): void {
	if (holding == surface) {
		stop(`vulkan window: surface ${surface} closes while it holds an acquired swapchain image`);
	}
	const at = screenAt(surface, "voidVulkanSurfaceClose");
	let chain = screens[at].chain;
	screens.splice(at, 1);
	const released = releaseSurface(chain);
	if (!released.ok) { stopOnSurface("releaseSurface", released.error); }
}
