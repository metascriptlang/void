import { dx12PointerBits, dx12SubmitPresent, dx12TearingSupported } from "../d3d12.h";
import { slotOf, textureRecords } from "../../pool.ms";
import * as descriptor from "../descriptor.ms";
import { NativeError, stop } from "../frame.ms";
import * as resources from "../resources.ms";
import * as surface from "../surface.ms";
import { STATE_PRESENT, STATE_RENDER_TARGET, settledAt, transition } from "../tracker.ms";
import {
	Canvas,
	NO_CANVAS,
	bindCanvas,
	releaseCanvas,
	setupSamples,
	sizeCanvas,
	swapchainColor,
} from "./canvas.ms";
import {
	adapter,
	commanded,
	descriptors,
	device,
	drained,
	natives,
	queue,
	ran,
	removed,
	stopOnFrame,
} from "./device.ms";
import { idleSerial } from "./diagnostics.ms";

@include("dxgi.h");
extern const DXGI_ERROR_DEVICE_REMOVED: int32;

export struct NativeSwapchain {
	width: int32;
	height: int32;
	sampleCount: int32;
	renderView: Ptr<void> | null;
	resolveView: Ptr<void> | null;
	depthStencilView: Ptr<void> | null;
}

struct OpenSurface {
	chain: surface.Swapchain;
	canvas: Canvas;
}

export let surfaces: Vec<OpenSurface> = [];
let surfaceCount: uint32 = 0;

function surfaceAt(id: uint32, call: string): int32 {
	for (let i: int32 = 0; i < surfaces.length; i++) {
		if (surfaces[i].chain.id == id) { return i; }
	}
	stop(`${call} on d3d12 surface ${id}, which openSurface did not open or which was closed`);
}

@noinline function stopOnExtent(call: string, width: int32, height: int32): never {
	stop(`${call} at ${width}x${height}, which is not a drawable size`);
}

export function openSurface(
	window: uint64,
	composition: boolean,
	width: int32,
	height: int32,
	presentMode: int32,
): uint32 {
	if (device == 0) { stop("openSurface before requestDevice opened the D3D12 device"); }
	if (width <= 0 || height <= 0) { stopOnExtent("openSurface", width, height); }
	const format = natives.textures[slotOf(swapchainColor)].info.renderTarget;
	if (!surface.flipFormat(format)) {
		const canvas: string = textureRecords.record(swapchainColor).format;
		stop(`a flip swapchain cannot present the canvas format '${canvas}'`);
	}
	let tearing: int32 = 0;
	if (presentMode == surface.PRESENT_MODE_IMMEDIATE) {
		commanded(dx12TearingSupported(adapter, tearing));
	}
	const made = surface.openSwapchain(
		natives.tracker,
		adapter,
		queue,
		window,
		composition,
		width,
		height,
		format,
		surface.planPresent(presentMode, tearing != 0),
	);
	if (!made.ok) { stopOnFrame("openSurface", made.error); }
	surfaceCount += 1;
	let chain = made.value;
	chain.id = surfaceCount;
	ran("openSurface", targetBuffers(chain));
	surfaces.push({ chain: chain, canvas: NO_CANVAS });
	const at = surfaces.length - 1;
	ran("openSurface", sizeCanvas(surfaces[at].canvas, width, height, setupSamples));
	return chain.id;
}

export function surfaceWaitable(id: uint32): uint64 {
	return surfaces[surfaceAt(id, "surfaceWaitable")].chain.waitable;
}

export function surfaceNative(id: uint32): uint64 {
	return surfaces[surfaceAt(id, "surfaceNative")].chain.native;
}

export function surfaceWidth(id: uint32): int32 {
	return surfaces[surfaceAt(id, "surfaceWidth")].chain.width;
}

export function surfaceHeight(id: uint32): int32 {
	return surfaces[surfaceAt(id, "surfaceHeight")].chain.height;
}

function unbindBackBuffer(): void {
	const color = slotOf(swapchainColor);
	natives.textures[color].native = 0;
	natives.textures[color].tracked = resources.NO_TRACKING;
	natives.textures[color].target = resources.NO_TARGET;
}

function targetBuffers(ref chain: surface.Swapchain): Result<void, NativeError> {
	const info = natives.textures[slotOf(swapchainColor)].info;
	for (const buffer of chain.buffers) {
		chain.targets.push(try descriptor.makeAttachment(descriptors, buffer, info, false));
	}
	return Result.ok(null);
}

function untargetBuffers(ref chain: surface.Swapchain): void {
	for (const target of chain.targets) { descriptor.freeAttachment(descriptors, false, target); }
	chain.targets.length = 0;
}

@noinline function stopOnUnsubmitted(call: string, id: uint32): never {
	stop(`${call} on surface ${id} while its back buffer holds drawing that was not submitted`);
}

function checkSubmitted(chain: surface.Swapchain, call: string): void {
	for (const tracked of chain.tracked) {
		if (!settledAt(natives.tracker, tracked, STATE_PRESENT)) {
			stopOnUnsubmitted(call, chain.id);
		}
	}
}

export function fitSurface(id: uint32, width: int32, height: int32): void {
	const at = surfaceAt(id, "fitSurface");
	if (surface.fits(surfaces[at].chain, width, height)) { return; }
	if (width <= 0 || height <= 0) { stopOnExtent("fitSurface", width, height); }
	checkSubmitted(surfaces[at].chain, "fitSurface");
	unbindBackBuffer();
	idleSerial();
	untargetBuffers(surfaces[at].chain);
	ran("fitSurface", surface.resizeSwapchain(natives.tracker, surfaces[at].chain, width, height));
	ran("fitSurface", targetBuffers(surfaces[at].chain));
	ran("fitSurface", sizeCanvas(surfaces[at].canvas, width, height, surfaces[at].canvas.samples));
}

export function presentSurface(id: uint32, modal: boolean): int32 {
	const at = surfaceAt(id, "presentSurface");
	if (removed) { return DXGI_ERROR_DEVICE_REMOVED; }
	checkSubmitted(surfaces[at].chain, "presentSurface");
	const call = surface.presentCall(surfaces[at].chain.plan, modal);
	commanded(dx12SubmitPresent(surfaces[at].chain.native, call.interval, call.flags));
	return 0;
}

export function closeSurface(id: uint32): void {
	const at = surfaceAt(id, "closeSurface");
	drained("closeSurface");
	if (!removed) {
		checkSubmitted(surfaces[at].chain, "closeSurface");
		idleSerial();
	}
	unbindBackBuffer();
	releaseCanvas(surfaces[at].canvas);
	untargetBuffers(surfaces[at].chain);
	surface.closeSwapchain(natives.tracker, surfaces[at].chain);
	surfaces.splice(at, 1);
}

export function acquireSwapchain(swapchain: NativeSwapchain): void {
	const at = surfaceOf(swapchain);
	drained("getCurrentTexture");
	bindBackBuffer(surfaces[at].chain);
	const samples = swapchain.sampleCount == 0 ? 1 : swapchain.sampleCount;
	ran(
		"getCurrentTexture",
		sizeCanvas(surfaces[at].canvas, swapchain.width, swapchain.height, samples),
	);
	bindCanvas(surfaces[at].canvas);
}

function surfaceOf(swapchain: NativeSwapchain): int32 {
	if (swapchain.resolveView !== null) {
		stop(
			"the backend owns the multisampled canvas and resolves it into the back buffer; " +
				"NativeSwapchain.resolveView stays null",
		);
	}
	if (swapchain.depthStencilView !== null) {
		stop("the backend owns the swapchain depth; NativeSwapchain.depthStencilView stays null");
	}
	if (swapchain.renderView === null) {
		stop("NativeSwapchain.renderView is null; it carries the d3d12 surface id");
	}
	let id: uint64 = 0;
	commanded(dx12PointerBits(swapchain.renderView, id));
	const at = surfaceAt(id as uint32, "getCurrentTexture");
	if (!surface.fits(surfaces[at].chain, swapchain.width, swapchain.height)) {
		stop(
			`getCurrentTexture at ${swapchain.width}x${swapchain.height} on surface ${id} ` +
				`of ${surfaces[at].chain.width}x${surfaces[at].chain.height}; ` +
				"fit the surface first",
		);
	}
	return at;
}

function bindBackBuffer(chain: surface.Swapchain): void {
	const index = surface.currentBuffer(chain);
	const color = slotOf(swapchainColor);
	const bound = natives.textures[color].tracked;
	if (bound != resources.NO_TRACKING && bound != chain.tracked[index]) {
		transition(natives.tracker, bound, STATE_PRESENT);
		if (!settledAt(natives.tracker, bound, STATE_PRESENT)) {
			stop(
				`getCurrentTexture on surface ${chain.id} while another surface's back buffer ` +
					"holds drawing that was not submitted",
			);
		}
	}
	natives.textures[color].native = chain.buffers[index];
	natives.textures[color].tracked = chain.tracked[index];
	natives.textures[color].target = chain.targets[index];
	transition(natives.tracker, chain.tracked[index], STATE_RENDER_TARGET);
}
