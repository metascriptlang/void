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
	texture,
	width,
} from "../../webgpu/device.ms";
import {
	GPULoadOp,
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
	PASS_VIEW_SLOTS,
	PassState,
	closeRenderPass,
	current,
	drawInto,
	openPass,
	openRenderPass,
	pass,
	screenDropped,
	stopInComputePass,
	stopOnOpenPass,
} from "./openPass";
import { PixelFormat } from "./pixelFormat";
import { DOOR_MAX_COLOR_ATTACHMENTS } from "./slots";
import { DOOR_STAT_PASSES, countStat, countedThisFrame } from "./stats";
import { mipSide } from "./textureBytes";
import { doorViewAlive, doorViewImage } from "./views";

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
	view: uint32;
	format: PixelFormat;
	load: LoadAction;
	clear: Vec4;
	generation: int32;
}

export struct DepthAttachment {
	view: uint32;
	format: PixelFormat;
	load: LoadAction;
	store: StoreAction;
	clear: float32;
	// The value a DepthStencil view's stencil is cleared to; null loads it. The store follows
	// `store`.
	stencilClear: uint8 | null;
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

// A pass is as large as the first view it attaches, at that view's level.
function openTargetPass(views: uint32[PASS_VIEW_SLOTS]): void {
	let passWidth: int32 = 0;
	let passHeight: int32 = 0;
	for (const view of views) {
		if (view == 0) { continue; }
		const attachment: GPUTextureView = { id: view };
		const level = attachment.baseMipLevel();
		passWidth = mipSide(attachment.texture().width(), level);
		passHeight = mipSide(attachment.texture().height(), level);
		break;
	}
	openRenderPass(PassState.Target, views, passWidth, passHeight);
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

export function doorBeginPass(
	colors: Readonly<Span<ColorAttachment>>, depth: DepthAttachment, name: string,
): void {
	if ((colors.length as int32) > DOOR_MAX_COLOR_ATTACHMENTS) {
		stop("beginPass takes at most " + String(DOOR_MAX_COLOR_ATTACHMENTS) +
			" color attachments, given " + String(colors.length));
	}
	stopOnOpenPass("beginPass");
	let descriptor = { label: name } as GPURenderPassDescriptor;
	for (let i = 0; i < (colors.length as int32); i++) {
		const view = colors[i].view;
		if (view == 0) { continue; }
		if (doorViewAlive(view) == 0) {
			stop("beginPass on color attachment " + String(i) + ", whose view " + String(view) +
				" is not alive");
		}
		descriptor.colorAttachments[i] = {
			view: { id: view },
			resolveTarget: { id: 0 },
			clearValue: {
				r: colors[i].clear.x,
				g: colors[i].clear.y,
				b: colors[i].clear.z,
				a: colors[i].clear.w,
			},
			loadOp: LOAD_OPS[colors[i].load as int32],
			storeOp: "store",
		};
	}
	if (depth.view != 0) {
		if (doorViewAlive(depth.view) == 0) {
			stop("beginPass on the depth attachment, whose view " + String(depth.view) +
				" is not alive");
		}
		const depthImage: GPUTexture = { id: doorViewImage(depth.view) };
		if (depth.stencilClear != null && depthImage.format() != "depth24plus-stencil8") {
			stop("beginPass clears the stencil of the depth attachment, whose view " +
				String(depth.view) + " has no stencil bits; DepthStencil does");
		}
		descriptor.depthStencilAttachment = withStencilOps({
			view: { id: depth.view },
			depthClearValue: depth.clear,
			depthLoadOp: LOAD_OPS[depth.load as int32],
			depthStoreOp: STORE_OPS[depth.store as int32],
		}, depthImage, depth.stencilClear);
	}
	descriptor.timestampWrites = timestampsOf(name);
	drawInto(frameEncoder().beginRenderPass(descriptor));
	countStat(DOOR_STAT_PASSES, 1);
	let views: uint32[PASS_VIEW_SLOTS] = [0, 0, 0, 0, 0];
	for (let i = 0; i < (colors.length as int32); i++) { views[i] = colors[i].view; }
	views[DOOR_MAX_COLOR_ATTACHMENTS] = depth.view;
	openTargetPass(views);
}

export function doorBeginColorPass(
	view: uint32,
	red: float32,
	green: float32,
	blue: float32,
	alpha: float32,
): void {
	stopOnOpenPass("beginColorPass");
	if (doorViewAlive(view) == 0) {
		stop("beginColorPass on view " + String(view) + ", which is not a live attachment");
	}
	let descriptor = { label: null } as GPURenderPassDescriptor;
	descriptor.colorAttachments[0] = {
		view: { id: view },
		resolveTarget: { id: 0 },
		clearValue: { r: red, g: green, b: blue, a: alpha },
		loadOp: "clear",
		storeOp: "store",
	};
	descriptor.timestampWrites = timestampsOf("color");
	drawInto(frameEncoder().beginRenderPass(descriptor));
	countStat(DOOR_STAT_PASSES, 1);
	openTargetPass([view, 0, 0, 0, 0]);
}

export function openScreenPass(
	swapchain: GPUNativeSwapchain,
	red: float32,
	green: float32,
	blue: float32,
	alpha: float32,
): void {
	openRenderPass(PassState.Screen, [0, 0, 0, 0, 0], swapchain.width, swapchain.height);
	if (screenDropped) { return; }
	const screen = getCurrentTexture(swapchain).createView({ label: null });
	const depth = getCurrentDepthTexture();
	if (screenPass.colorAttachments[0].view.id != screen.id || screenDepth != depth.id) {
		screenPass = { label: null } as GPURenderPassDescriptor;
		screenPass.colorAttachments[0] = {
			view: screen,
			resolveTarget: { id: 0 },
			clearValue: { r: red, g: green, b: blue, a: alpha },
			loadOp: "clear",
			storeOp: "store",
		};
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
	screenPass.colorAttachments[0].clearValue = { r: red, g: green, b: blue, a: alpha };
	screenPass.timestampWrites = timestampsOf("screen");
	drawInto(frameEncoder().beginRenderPass(screenPass));
	countStat(DOOR_STAT_PASSES, 1);
}

export function doorEndPass(): void {
	if (openPass == PassState.None) { stop("endPass with no pass open"); }
	stopInComputePass("endPass");
	if (!screenDropped) { pass.end(); }
	closeRenderPass();
}

// The open screen pass's number in this frame while no pipeline has been applied in it, else 0.
export function doorBlankScreenPass(): int64 {
	return openPass == PassState.Screen && current < 0 ? countedThisFrame(DOOR_STAT_PASSES) : 0;
}

test "the pass tables hold one entry per member of the enum that indexes them" {
	assert LOAD_OPS.length as int32 == (LoadAction.DontCare as int32) + 1;
	assert STORE_OPS.length as int32 == (StoreAction.DontCare as int32) + 1;
}
