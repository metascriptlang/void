import { Vec4 } from "../../math/vec4";
import {
	GPUNativeSwapchain,
	baseMipLevel,
	beginRenderPass,
	createView,
	end,
	format,
	getCurrentDepthTexture,
	getCurrentTexture,
	height,
	setViewport,
	texture,
	width,
} from "../../webgpu/device.ms";
import {
	GPUColor,
	GPULoadOp,
	GPURenderPassColorAttachment,
	GPURenderPassDepthStencilAttachment,
	GPURenderPassDescriptor,
	GPUStoreOp,
	GPUTexture,
	GPUTextureView,
} from "../../webgpu/types.ms";
import { stop } from "../stop";
import { frameEncoder } from "./frame";
import { timestampsOf } from "./gpuTimes";
import {
	NO_PASS_VIEWS,
	PASS_VIEW_SLOTS,
	PassState,
	closeRenderPass,
	currentPipeline,
	drawInto,
	openPass,
	openRenderPass,
	pass,
	passHeight,
	passWidth,
	screenDropped,
	stopInComputePass,
	stopOnOpenPass,
} from "./openPass";
import { PixelFormat } from "./pixelFormat";
import { DOOR_MAX_COLOR_ATTACHMENTS } from "./slots";
import { DOOR_STAT_PASSES, countStat, countedThisFrame } from "./stats";
import { mipSide } from "./textureBytes";
import { doorViewAlive, doorViewImage } from "./views";
import { ImageViewId, NO_VIEW } from "../handles";

export enum LoadAction {
	Clear,
	Load,
	DontCare,
}

// A depth attachment left at DontCare is discarded at the end of the pass on Metal and WebGPU:
// a depth read later needs Store.
export enum StoreAction {
	Store,
	DontCare,
}

export struct ColorAttachment {
	view: ImageViewId;
	format: PixelFormat;
	load: LoadAction;
	clear: Vec4;
	generation: int32;
}

export struct DepthAttachment {
	view: ImageViewId;
	format: PixelFormat;
	load: LoadAction;
	store: StoreAction;
	clear: float32;
	// The value a DepthStencil view's stencil is cleared to; null loads it. The store follows
	// `store`.
	stencilClear: uint8 | null;
	// RenderTarget.reversed of the target it is of; `clear` is as the device takes it.
	reversed: boolean;
	generation: int32;
}

// WebGPU has no DontCare load: it clears.
const LOAD_OPS: GPULoadOp[3] = ["clear", "load", "clear"];
const STORE_OPS: GPUStoreOp[2] = ["store", "discard"];

// The screen pass's descriptor, built when the swapchain's view ids change: a frame refreshes
// only the clear color and the timestamp writes.
let screenPass: GPURenderPassDescriptor = { label: null } as GPURenderPassDescriptor;
let screenDepth: uint32 = 0;

export function forgetScreenPass(): void {
	screenPass = { label: null } as GPURenderPassDescriptor;
	screenDepth = 0;
}

function startPass(descriptor: GPURenderPassDescriptor): void {
	drawInto(frameEncoder().beginRenderPass(descriptor));
	countStat(DOOR_STAT_PASSES, 1);
}

// A pass is as large as the first view it attaches, at that view's level.
function startTargetPass(
	descriptor: GPURenderPassDescriptor, views: ImageViewId[PASS_VIEW_SLOTS],
): void {
	startPass(descriptor);
	let passWidth: int32 = 0;
	let passHeight: int32 = 0;
	for (const view of views) {
		if (view == NO_VIEW) { continue; }
		const attachment: GPUTextureView = { id: view };
		const level = attachment.baseMipLevel();
		passWidth = mipSide(attachment.texture().width(), level);
		passHeight = mipSide(attachment.texture().height(), level);
		break;
	}
	openRenderPass(PassState.Target, views, passWidth, passHeight);
}

function clearedTo(
	view: GPUTextureView, clearValue: GPUColor,
): GPURenderPassColorAttachment {
	return { view, resolveTarget: { id: 0 }, clearValue, loadOp: "clear", storeOp: "store" };
}

function colorAttachmentOf(color: ColorAttachment, index: int32): GPURenderPassColorAttachment {
	if (doorViewAlive(color.view) == 0) {
		stop(`beginPass on color attachment ${index}, whose view ${color.view} is not alive`);
	}
	return {
		view: { id: color.view },
		resolveTarget: { id: 0 },
		clearValue: { r: color.clear.x, g: color.clear.y, b: color.clear.z, a: color.clear.w },
		loadOp: LOAD_OPS[color.load as int32],
		storeOp: "store",
	};
}

// The stencil aspect of a depth attachment: only a depth24plus-stencil8 view has one, and the
// pass then clears it to `clear` or loads it when that is null, and stores it as it stores depth.
function withStencilOps(
	attachment: GPURenderPassDepthStencilAttachment,
	texture: GPUTexture,
	clear: uint8 | null,
): GPURenderPassDepthStencilAttachment {
	if (texture.format() != "depth24plus-stencil8") { return attachment; }
	let stencil = attachment;
	stencil.stencilLoadOp = clear == null ? "load" : "clear";
	stencil.stencilClearValue = clear == null ? 0 : clear as uint32;
	stencil.stencilStoreOp = attachment.depthStoreOp;
	return stencil;
}

function depthAttachmentOf(depth: DepthAttachment): GPURenderPassDepthStencilAttachment {
	if (doorViewAlive(depth.view) == 0) {
		stop(`beginPass on the depth attachment, whose view ${depth.view} is not alive`);
	}
	const image: GPUTexture = { id: doorViewImage(depth.view) };
	if (depth.stencilClear != null && image.format() != "depth24plus-stencil8") {
		stop(`beginPass clears the stencil of the depth attachment, whose view ${depth.view} ` +
			"has no stencil bits; DepthStencil does");
	}
	return withStencilOps({
		view: { id: depth.view },
		depthClearValue: depth.clear,
		depthLoadOp: LOAD_OPS[depth.load as int32],
		depthStoreOp: STORE_OPS[depth.store as int32],
	}, image, depth.stencilClear);
}

export function doorBeginPass(
	colors: Readonly<Span<ColorAttachment>>, depth: DepthAttachment, name: string,
): void {
	const count = colors.length as int32;
	if (count > DOOR_MAX_COLOR_ATTACHMENTS) {
		stop(`beginPass takes at most ${DOOR_MAX_COLOR_ATTACHMENTS} color attachments, ` +
			`given ${count}`);
	}
	stopOnOpenPass("beginPass");
	let descriptor = { label: name } as GPURenderPassDescriptor;
	let views: ImageViewId[PASS_VIEW_SLOTS] = NO_PASS_VIEWS;
	for (let i = 0; i < count; i++) {
		if (colors[i].view == NO_VIEW) { continue; }
		views[i] = colors[i].view;
		descriptor.colorAttachments[i] = colorAttachmentOf(colors[i], i);
	}
	if (depth.view != NO_VIEW) {
		views[DOOR_MAX_COLOR_ATTACHMENTS] = depth.view;
		descriptor.depthStencilAttachment = depthAttachmentOf(depth);
	}
	descriptor.timestampWrites = timestampsOf(name);
	startTargetPass(descriptor, views);
}

export function doorBeginColorPass(
	view: ImageViewId,
	red: float32,
	green: float32,
	blue: float32,
	alpha: float32,
): void {
	stopOnOpenPass("beginColorPass");
	if (doorViewAlive(view) == 0) {
		stop(`beginColorPass on view ${view}, which is not a live attachment`);
	}
	let descriptor = { label: null } as GPURenderPassDescriptor;
	descriptor.colorAttachments[0] =
		clearedTo({ id: view }, { r: red, g: green, b: blue, a: alpha });
	descriptor.timestampWrites = timestampsOf("color");
	startTargetPass(descriptor, [view, NO_VIEW, NO_VIEW, NO_VIEW, NO_VIEW]);
}

// With `clearApart` the screen is cleared in a pass of its own and drawn in one that loads it, as Bevy's
// opaque and transparent 2D passes do (core_2d/main_transparent_pass_2d_node.rs:55 @2bddbdfd7).
export function openScreenPass(
	swapchain: GPUNativeSwapchain, clear: GPUColor, clearApart: boolean = false,
): void {
	openRenderPass(PassState.Screen, NO_PASS_VIEWS, swapchain.width, swapchain.height);
	if (screenDropped) { return; }
	const screen = getCurrentTexture(swapchain).createView({ label: null });
	const depth = getCurrentDepthTexture();
	if (screenPass.colorAttachments[0].view.id != screen.id || screenDepth != depth.id) {
		screenPass = { label: null } as GPURenderPassDescriptor;
		screenPass.colorAttachments[0] = clearedTo(screen, clear);
		// The samples are resolved as the pass ends, and every screen pass clears them.
		if (swapchain.sampleCount > 1) { screenPass.colorAttachments[0].storeOp = "discard"; }
		if (depth.id != 0) {
			screenPass.depthStencilAttachment = withStencilOps({
				view: depth.createView({ label: null }),
				depthClearValue: 1,
				depthLoadOp: "clear",
				depthStoreOp: "discard",
			}, depth, 0);
		}
		screenDepth = depth.id;
	}
	screenPass.colorAttachments[0].clearValue = clear;
	const apart: boolean = clearApart && depth.id == 0 && swapchain.sampleCount == 1;
	if (apart) {
		screenPass.timestampWrites = timestampsOf("clear");
		startPass(screenPass);
		pass.end();
	}
	screenPass.colorAttachments[0].loadOp = apart ? "load" : "clear";
	screenPass.timestampWrites = timestampsOf("screen");
	startPass(screenPass);
	screenPass.colorAttachments[0].loadOp = "clear";
}

export function doorEndPass(): void {
	if (openPass == PassState.None) { stop("endPass with no pass open"); }
	stopInComputePass("endPass");
	if (!screenDropped) { pass.end(); }
	closeRenderPass();
}

// The open screen pass's number in this frame, 0 with none open.
export function doorScreenPass(): int64 {
	return openPass == PassState.Screen ? countedThisFrame(DOOR_STAT_PASSES) : 0;
}

// The same while no pipeline has been applied in it, else 0.
export function doorBlankScreenPass(): int64 { return currentPipeline < 0 ? doorScreenPass() : 0; }

// Whether the open pass is the screen's and has a depth buffer.
export function doorScreenHasDepth(): boolean {
	return openPass == PassState.Screen && !screenDropped && screenDepth != 0;
}

// Where the screen pass's draws stand in its depth buffer from here on: a vertex at clip z 0 at `near`
// and one at 1 at `far`.
export function doorApplyDepthRange(near: float32, far: float32): void {
	if (screenDropped) { return; }
	if (!doorScreenHasDepth()) {
		stop("applyDepthRange outside a screen pass with a depth buffer, which setScreenDepth(true) " +
			"asks for before gfxSetup");
	}
	pass.setViewport(0.0, 0.0, passWidth as float32, passHeight as float32, near, far);
}

test "the pass tables hold one entry per member of the enum that indexes them" {
	assert LOAD_OPS.length as int32 == (LoadAction.DontCare as int32) + 1;
	assert STORE_OPS.length as int32 == (StoreAction.DontCare as int32) + 1;
}
